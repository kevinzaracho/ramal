# Ramal

El grafo de commits de VS Code (Control de código fuente → Graph), como app nativa de macOS.
Una ventana angosta para tener abierta al costado del monitor: carriles de colores, ramas y tags,
cambios sin confirmar, la tarjeta con el detalle de cada commit y fetch / pull / push.

*Ramal*, como los del tren: la vía que se abre de la línea principal, igual que una rama en git.

<p align="center">
  <img src="docs/captura.png" width="760" alt="Ramal con un repo de ejemplo: el grafo con ramas, merges y autores, los cambios sin confirmar desplegados y la tarjeta de un commit">
</p>

## Instalar

```bash
make cert      # una sola vez: el certificado local de firma (ver abajo)
make install
```

`make install` compila, arma `Ramal.app` y la copia a `/Applications` (si estaba abierta, la
cierra antes). Para probarla sin instalarla: `make run`.

**No hace falta Xcode**, alcanzan las Command Line Tools (`xcode-select --install`).
Necesita macOS 26 o más nuevo.

### Permisos y firma

La primera vez que abre un repo del Escritorio (o Documentos, o un disco externo), macOS pregunta
si Ramal puede acceder a la carpeta. Hay que tocar **Permitir**: sin eso git no puede leer el
repo y la ventana se queda en «Abriendo…». Si algún día dijiste que no, se arregla en
Ajustes del Sistema → Privacidad y seguridad → Archivos y carpetas → Ramal.

macOS recuerda ese permiso según la firma de la app. `make cert` crea un certificado propio,
«Ramal (firma local)», en el llavero de inicio de sesión, y `scripts/build-app.sh` firma
siempre con él: cada build nueva es la misma app para macOS y el permiso queda. Sin el
certificado se firma «ad hoc», que funciona igual pero **cada build vuelve a pedir permiso**.

El certificado solo lo conoce esta Mac y no sirve para distribuir la app. Para borrarlo:
Acceso a Llaveros → Inicio de sesión → Mis certificados → «Ramal (firma local)».

## Qué hace

- **Grafo** con el mismo algoritmo de carriles que VS Code: el primer padre sigue en su columna,
  los merges abren carriles nuevos y las curvas son redondeadas.
- **Ramas y tags** como etiquetas: la rama actual resaltada, las remotas con nube, los tags con etiqueta.
- **Cambios sin confirmar** arriba de todo, con una línea punteada hasta HEAD.
- **Clic en un commit** muestra sus archivos con íconos y `+/−`; **clic en un archivo** abre el diff
  en su propia ventana (con números de línea y opción de cortar líneas largas).
- **Tarjeta al dejar el mouse** sobre un commit: autor, fecha relativa y exacta, mensaje completo,
  archivos y líneas cambiadas, ramas y el hash para copiar. Con la ventana angosta aparece afuera,
  del lado que haya lugar.
- **Filtro de ramas** como el «Auto» de VS Code: Auto (rama actual + su remota + main/master),
  Todas, o una rama puntual. Se recuerda por repo.
- **Barra de abajo** como la de VS Code: rama actual, `↓N ↑M` (tocalo para sincronizar: pull si
  estás atrás, push si estás adelante) y fetch.
- **Se actualiza sola**: mira el repo con FSEvents (un commit, un checkout, guardar un archivo) y
  vuelve a leer al volver a la app. Lee igual que VS Code, sin tomar el lock del index
  (`GIT_OPTIONAL_LOCKS=0`), así no molesta a otras herramientas.
- **Fetch automático** opcional cada 5, 15 o 30 minutos.
- Pull y push usan el PATH de tu shell, así los hooks de husky encuentran node. Los errores
  comunes (ramas divergentes, push rechazado, sin clave SSH, sin red) se explican en castellano.
- **Siempre encima** (el pin de la barra) y opción para verla en todos los escritorios.
- Buscar por mensaje, autor o hash; varias ventanas con un repo cada una; arrastrar una carpeta
  a la ventana para abrirla.

## Atajos

| Atajo | Qué hace |
|---|---|
| ⌘O | Abrir repositorio |
| ⌘N | Ventana nueva |
| ⌘R | Actualizar |
| ⌥⌘F / ⌥⌘L / ⌥⌘P | Fetch / Pull / Push |
| ⌥⌘H | Ir al commit actual (HEAD) |
| ⇧⌘C | Copiar el hash del commit elegido |
| ⌥⌘T | Siempre encima |
| ⌘F | Buscar commits |
| ↑ ↓ | Moverse por la lista |
| → ← | Mostrar / ocultar los archivos |
| Return o Espacio | Abrir (archivos del commit o diff) |
| ⌘C | Copiar el hash |
| Esc | Limpiar la búsqueda o la selección |
| ⌘, | Ajustes |

## Ajustes

- **Grafo**: orden (topológico como VS Code, o por fecha), densidad (compacta o cómoda),
  fechas en cada fila, tarjeta al pasar el mouse, cuántos commits cargar.
- **Ventana**: siempre encima, en todos los escritorios, fondo translúcido.
- **Remoto**: fetch automático.

## Compilar a mano

```bash
make app     # build/Ramal.app (el número de build es la cantidad de commits)
make cert    # crea el certificado local de firma (una vez)
make test    # tests del núcleo (Swift Testing)
make icon    # vuelve a dibujar el ícono (scripts/make-icon.swift)
make clean
```

Es un paquete de SwiftPM, sin proyecto de Xcode:

```
Sources/RamalCore/   lo que no es interfaz: correr git, leer su salida, calcular el grafo
Sources/Ramal/       la app (SwiftUI + un poco de AppKit)
Tests/               tests del núcleo
Resources/           Info.plist e ícono
scripts/             armar el .app y el ícono
```

### Sobre el SDK

El SDK de macOS 27 que traen las Command Line Tools declara `@State` como macro, y el plugin que
la expande solo viene con Xcode. Por eso, sin Xcode, `scripts/build-app.sh` y `make test` compilan
contra el SDK de macOS 26 (`/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk`); la app corre
igual en macOS 27. Si instalás Xcode, usa su SDK solo.

Por lo mismo, el código no usa `#Preview` ni `@Entry`.
