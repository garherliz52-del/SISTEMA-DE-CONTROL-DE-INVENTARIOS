% ABARROTES PILY - Inventario con programacion logica en SWI-Prolog.
% Interfaz rosa en el navegador, con los datos gestionados por Prolog.
% Ejecutar: swipl Inventario.pl
% Dentro de SWI-Prolog: ?- abrir_interfaz.

:- encoding(utf8).
:- use_module(library(http/thread_httpd)).
:- use_module(library(http/http_dispatch)).
:- use_module(library(http/http_json)).
:- use_module(library(http/http_files)).
:- use_module(library(www_browser)).
:- dynamic producto/3.
:- dynamic servidor_iniciado/0.

% Hechos iniciales: producto_base(Nombre, Existencia, Minimo).
producto_base(arroz, 15, 10).
producto_base(leche, 10, 8).
producto_base(aceite, 7, 5).
producto_base(azucar, 12, 6).
producto_base(sal, 20, 10).
producto_base(frijol, 18, 10).
producto_base(huevo, 30, 12).
producto_base(pan, 8, 10).
producto_base(cafe, 6, 8).
producto_base(galletas, 25, 10).
producto_base(refresco, 15, 12).
producto_base(agua, 20, 15).
producto_base(jabon, 9, 10).
producto_base(shampoo, 5, 8).
producto_base(papel_higienico, 12, 10).
producto_base(detergente, 7, 10).
producto_base(pasta_dental, 6, 5).
producto_base(atun, 14, 10).
producto_base(sopa, 22, 12).
producto_base(cereal, 4, 8).

% Regla logica principal: un producto necesita comprarse
% si su existencia es menor o igual que la cantidad minima.
necesita_reabastecer(Nombre) :-
    producto(Nombre, Existencia, Minimo),
    Existencia =< Minimo.

% Se pueden consultar los productos tambien en la terminal.
inventario :-
    forall(producto(Nombre, Cantidad, Minimo),
           format('~w: ~d unidades (minimo ~d)~n',
                  [Nombre, Cantidad, Minimo])).

% Reglas para las operaciones del inventario.
% La venta falla si no hay suficientes unidades.
vender(Nombre, Cantidad) :-
    integer(Cantidad), Cantidad > 0,
    producto(Nombre, Existencia, Minimo),
    Cantidad =< Existencia,
    Nueva is Existencia - Cantidad,
    retract(producto(Nombre, Existencia, Minimo)),
    assertz(producto(Nombre, Nueva, Minimo)).

reabastecer(Nombre, Cantidad) :-
    integer(Cantidad), Cantidad > 0,
    producto(Nombre, Existencia, Minimo),
    Nueva is Existencia + Cantidad,
    retract(producto(Nombre, Existencia, Minimo)),
    assertz(producto(Nombre, Nueva, Minimo)).

% Las rutas se toman de la carpeta donde esta Inventario.pl.
archivo_local(Nombre, Ruta) :-
    source_file(abrir_interfaz, Archivo),
    file_directory_name(Archivo, Carpeta),
    directory_file_path(Carpeta, Nombre, Ruta).

% El archivo inventario_datos.pl conserva los cambios al cerrar Prolog.
% La primera vez se crean las existencias iniciales.
cargar_datos :-
    retractall(producto(_, _, _)),
    archivo_local('inventario_datos.pl', Ruta),
    ( exists_file(Ruta) ->
        setup_call_cleanup(
            open(Ruta, read, Entrada, [encoding(utf8)]),
            leer_datos(Entrada),
            close(Entrada))
    ;   forall(producto_base(N, E, M), assertz(producto(N, E, M)))
    ).

leer_datos(Entrada) :-
    read_term(Entrada, Termino, []),
    ( Termino == end_of_file -> true
    ; ( Termino = producto(N, E, M),
        atom(N), integer(E), E >= 0,
        integer(M), M >= 0 ->
          assertz(producto(N, E, M))
      ; true
      ),
      leer_datos(Entrada)
    ).

guardar_datos :-
    archivo_local('inventario_datos.pl', Ruta),
    setup_call_cleanup(
        open(Ruta, write, Salida, [encoding(utf8)]),
        forall(producto(N, E, M),
               format(Salida, '~q.~n', [producto(N, E, M)])),
        close(Salida)).

% Rutas de la interfaz y de la API.
:- http_handler(root(.), pagina_principal, [method(get)]).
:- http_handler(root('logo_pily.png'), pagina_logo, [method(get)]).
:- http_handler(root('api/inventario'), api_inventario, [method(get)]).
:- http_handler(root('api/movimiento'), api_movimiento, [method(post)]).

pagina_principal(Peticion) :-
    archivo_local('index.html', Archivo),
    http_reply_file(Archivo, [mime_type('text/html')], Peticion).

pagina_logo(Peticion) :-
    archivo_local('logo_pily.png', Archivo),
    http_reply_file(Archivo, [mime_type('image/png')], Peticion).

% Enviar los productos y su estado a la interfaz.
api_inventario(_Peticion) :-
    with_mutex(abarr_pily,
        findall(_{nombre:N, existencia:E, minimo:M, estado:Estado},
                (producto(N, E, M),
                 (necesita_reabastecer(N) -> Estado = comprar
                 ; Estado = suficiente)),
                Lista)),
    reply_json_dict(_{productos:Lista}).

% Recibir una venta o entrada de mercancia desde los botones.
api_movimiento(Peticion) :-
    ( catch(http_read_json_dict(Peticion, Datos), _, fail),
      get_dict(accion, Datos, Accion), string(Accion),
      get_dict(producto, Datos, NombreTexto), string(NombreTexto),
      atom_string(Nombre, NombreTexto),
      get_dict(cantidad, Datos, Cantidad),
      integer(Cantidad), Cantidad > 0
    -> with_mutex(abarr_pily,
                  efectuar(Accion, Nombre, Cantidad, Respuesta))
    ;  Respuesta = _{ok:false,
                    mensaje:'Ingresa un producto y una cantidad valida.'}
    ),
    reply_json_dict(Respuesta).

efectuar("vender", Nombre, Cantidad, Respuesta) :- !,
    ( producto(Nombre, Existencia, _Minimo) ->
        ( Cantidad =< Existencia ->
            vender(Nombre, Cantidad),
            guardar_datos,
            ( necesita_reabastecer(Nombre) ->
                format(string(Msg),
                       'Venta registrada. ALERTA: ~w necesita reabastecerse.',
                       [Nombre])
            ; format(string(Msg),
                     'Venta de ~d unidad(es) de ~w registrada.',
                     [Cantidad, Nombre])
            ),
            Respuesta = _{ok:true, mensaje:Msg}
        ; Respuesta = _{ok:false,
                       mensaje:'No hay suficientes unidades disponibles.'}
        )
    ; Respuesta = _{ok:false, mensaje:'El producto no existe.'}
    ).

efectuar("reabastecer", Nombre, Cantidad, Respuesta) :- !,
    ( producto(Nombre, _, _) ->
        reabastecer(Nombre, Cantidad),
        guardar_datos,
        format(string(Msg),
               'Se agregaron ~d unidad(es) de ~w al inventario.',
               [Cantidad, Nombre]),
        Respuesta = _{ok:true, mensaje:Msg}
    ; Respuesta = _{ok:false, mensaje:'El producto no existe.'}
    ).

efectuar(_, _, _, _{ok:false, mensaje:'Operacion no reconocida.'}).

% Ejecutar abrir_interfaz. para abrir el programa.
abrir_interfaz :-
    ( servidor_iniciado -> true
    ; cargar_datos,
      http_server(http_dispatch, [port(localhost:8080)]),
      assertz(servidor_iniciado)
    ),
    writeln('Abarrotes Pily: http://localhost:8080/'),
    ( catch(www_open_url('http://localhost:8080/'), _, fail) -> true
    ; writeln('Abre http://localhost:8080/ en Firefox o Chrome.')
    ).
