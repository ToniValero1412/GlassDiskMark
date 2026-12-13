<div align="center">

<img src="docs/icon.png" width="128" alt="Icono de GlassDiskMark">

# GlassDiskMark

**Medidor de velocidad de disco para macOS, nativo y sin dependencias.**
El clásico de los benchmarks de Windows, traído al Mac.

![macOS 15+](https://img.shields.io/badge/macOS-15%2B-000000?logo=apple&logoColor=white)
![Universal](https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-universal-4A90D9)
![Swift](https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white)
![Licencia MIT](https://img.shields.io/badge/licencia-MIT-blue)
![Versión](https://img.shields.io/badge/versi%C3%B3n-0.3-lightgrey)

<img src="docs/screenshot.png" width="720" alt="Ventana de GlassDiskMark con los resultados de las ocho pruebas">

</div>

---

## ¿Qué es?

GlassDiskMark mide la velocidad de lectura y escritura de cualquier disco del Mac (el SSD interno, un disco externo, una memoria USB o una carpeta concreta) con las mismas pruebas que se usan para comparar unidades en Windows: **secuencial** con bloques grandes y **aleatoria 4K**, con cola profunda y sin ella.

Nace porque AmorphousDiskMark, la alternativa habitual en Mac, no está disponible en la App Store de la Unión Europea. Su interfaz está inspirada en [CrystalDiskMark](https://crystalmark.info/), con acentos en azul. **No es un proyecto oficial ni tiene relación con sus autores**; tampoco usa su código (ver [Créditos](#créditos-y-aviso)).

## Características

- **8 pruebas por pasada**: 4 de lectura y 4 de escritura, con tres perfiles (ver [Pruebas](#pruebas)), incluido uno nativo de macOS que mide el rendimiento aleatorio real en Mac con chip Apple.
- **Mediciones sin trampas**: la caché de macOS se desactiva (`F_NOCACHE`) y el archivo de prueba se llena de datos aleatorios, así que no hay compresión ni lecturas desde la RAM que inflen los números.
- **Cualquier destino**: discos internos y externos, o una carpeta elegida a mano.
- **Unidades intercambiables**: MB/s, GB/s, IOPS o latencia media en µs.
- **Varias pasadas por prueba** (1–9); se queda la mejor.
- **Progreso en el título de la ventana** (`Preparing… 45%`, `RND4K Q1T1 [Read] (2/3)`).
- **Informe de texto** para copiar (⇧⌘C) o guardar (⌘S), con resultados, IOPS, latencias, configuración y modelo del disco.
- **Captura como imagen** (⇧⌘S): guarda la ventana con los resultados en PNG, lista para compartir. No pide permiso de grabación de pantalla.
- **Modelo del disco** (por ejemplo `APPLE SSD AP0256Z`) al pasar el ratón por el desplegable de discos y en el informe. El número de serie no se muestra nunca.
- **Campo de comentario** para anotar el modelo de disco o el equipo.
- **Modo terminal** para scripts y comparativas.
- **Limpio**: el archivo temporal se borra al terminar, al detener la prueba o al salir. Si la app se cierra de golpe, los restos se borran solos la próxima vez que se abre.
- **Binario universal**: funciona en Mac con Apple Silicon e Intel. Un solo ejecutable de unos 1,2 MB, sin dependencias externas.

## Pruebas

| Prueba | Bloque | Patrón | Qué representa |
|---|---|---|---|
| **SEQ1M Q8T1** | 1 MiB | Secuencial, 8 peticiones simultáneas | Velocidad máxima: copiar archivos grandes |
| **SEQ128K Q32T1** | 128 KiB | Secuencial, 32 peticiones | Rendimiento máximo con bloques medianos (perfil NVMe) |
| **SEQ1M Q1T1** | 1 MiB | Secuencial, 1 petición | Copias "de una en una" (perfil Default) |
| **RND4K Q32T16** | 4 KiB | Aleatorio, 32 × 16 peticiones | Carga pesada en paralelo (perfil NVMe) |
| **RND4K Q32T1** | 4 KiB | Aleatorio, 32 peticiones | Carga paralela moderada (perfil Default) |
| **RND4K Q1T1** | 4 KiB | Aleatorio, 1 petición | **La más realista para el uso diario**: abrir apps, arrancar el sistema |
| **RND16K Q32T16** | 16 KiB | Aleatorio, 32 × 16 peticiones | Carga paralela con el tamaño de página de macOS (perfil macOS) |
| **RND16K Q1T1** | 16 KiB | Aleatorio, 1 petición | Uso diario con el tamaño de página de macOS (perfil macOS) |

Perfiles, en el menú **Settings → Profile**:

| Perfil | Pruebas |
|---|---|
| **NVMe SSD** (por defecto) | SEQ1M Q8T1 · SEQ128K Q32T1 · RND4K Q32T16 · RND4K Q1T1 |
| **Default** | SEQ1M Q8T1 · SEQ1M Q1T1 · RND4K Q32T1 · RND4K Q1T1 |
| **macOS (16K)** | SEQ1M Q8T1 · SEQ128K Q32T1 · RND16K Q32T16 · RND16K Q1T1 |

> **Q** es la profundidad de cola (peticiones en vuelo por hilo) y **T** el número de hilos.
>
> Los perfiles **NVMe SSD** y **Default** usan las mismas pruebas que CrystalDiskMark, para poder comparar. En un Mac con chip Apple, el perfil **macOS (16K)** refleja mejor lo que rinde el SSD en aleatorio: ver [por qué la escritura 4K sale baja en Mac](#por-qué-la-escritura-4k-sale-baja-en-mac).

## Requisitos

- macOS 15 Sequoia o posterior.
- Mac con Apple Silicon o Intel. La parte Intel se ha probado con Rosetta, no en un Mac Intel real.
- Para compilar: las **herramientas de línea de comandos de Apple** (no hace falta Xcode completo). Si no las tienes, instálalas con:

  ```bash
  xcode-select --install
  ```

## Compilar e instalar

```bash
git clone https://github.com/ToniValero1412/GlassDiskMark.git
cd GlassDiskMark
./build.sh
```

El script compila con `swiftc` para Apple Silicon e Intel, une las dos versiones en un binario universal, genera el icono, monta `build/GlassDiskMark.app` y la firma localmente. Para instalarla:

```bash
cp -R build/GlassDiskMark.app /Applications/
```

> Al compilarla tú mismo no aparece el aviso de Gatekeeper.

### Descargar la app ya compilada

En [Releases](https://github.com/ToniValero1412/GlassDiskMark/releases) está el `.zip` con la app. No está firmada con un certificado de Apple ni notarizada, así que macOS la bloquea la primera vez:

1. Descomprime el `.zip` y mueve **GlassDiskMark.app** a Aplicaciones.
2. Ábrela. macOS dirá que no puede comprobar el desarrollador: pulsa **Hecho**.
3. Ve a **Ajustes del Sistema → Privacidad y seguridad**, baja hasta el aviso de GlassDiskMark y pulsa **Abrir igualmente**.

Solo hace falta la primera vez. Si prefieres no hacerlo, compílala tú mismo con los pasos de arriba.

## Uso

1. Elige el **número de pasadas**, el **tamaño del archivo de prueba** y el **disco** en los desplegables de arriba.
2. Pulsa **All** para lanzar todas las pruebas, o el botón de una fila para lanzar solo esa.
3. Mientras corre, **All** pasa a ser **Stop**.
4. Pasa el ratón por una casilla para ver MB/s, IOPS y latencia a la vez, y por el desplegable de discos para ver el modelo del disco.

| Atajo | Acción |
|---|---|
| ⌘R | Ejecutar todas las pruebas |
| ⌘. | Detener |
| ⇧⌘C | Copiar el informe de resultados |
| ⌘S | Guardar el informe como texto |
| ⇧⌘S | Guardar la ventana como imagen PNG |

En **Settings** también se ajustan el tiempo de medida de cada prueba (*Measure Time*, por defecto 5 s) y la pausa entre pruebas (*Interval Time*, por defecto 1 s).

### Ejemplo de informe

El informe de la captura de arriba, de un MacBook con SSD interno de 256 GB (con 1 s por prueba para escribir menos en el SSD):

```text
------------------------------------------------------------------------------
GlassDiskMark 0.3 arm64
------------------------------------------------------------------------------
* MB/s = 1,000,000 bytes/s
* KB = 1000 bytes, KiB = 1024 bytes

[Read]
  SEQ   1MiB (Q=  8, T= 1):   1740.362 MB/s [   1659.7 IOPS] <  4809.30 us>
  SEQ 128KiB (Q= 32, T= 1):   1753.350 MB/s [  13377.0 IOPS] <  2389.63 us>
  RND   4KiB (Q= 32, T=16):    638.520 MB/s [ 155888.6 IOPS] <   407.15 us>
  RND   4KiB (Q=  1, T= 1):     57.346 MB/s [  14000.4 IOPS] <    71.41 us>

[Write]
  SEQ   1MiB (Q=  8, T= 1):   1534.386 MB/s [   1463.3 IOPS] <  4346.64 us>
  SEQ 128KiB (Q= 32, T= 1):   1410.183 MB/s [  10758.8 IOPS] <  2380.29 us>
  RND   4KiB (Q= 32, T=16):     82.307 MB/s [  20094.5 IOPS] <  2884.09 us>
  RND   4KiB (Q=  1, T= 1):     26.824 MB/s [   6548.7 IOPS] <   151.68 us>

Profile: NVMe SSD
   Test: 1 GiB (x3) [Macintosh HD 28% (64/228GiB)]
  Drive: APPLE SSD AP0256Z [Apple Fabric, Internal, SSD]
   Time: Measure 1 sec / Interval 1 sec
   Date: 13/12/2026, 23:25:47
     OS: macOS 27.2.1
```

## Modo terminal

El mismo ejecutable funciona sin ventana:

```bash
/Applications/GlassDiskMark.app/Contents/MacOS/GlassDiskMark --cli --size 1024 --duration 5 --runs 3
```

| Opción | Por defecto | Descripción |
|---|---|---|
| `--dir RUTA` | carpeta temporal | Dónde crear el archivo de prueba |
| `--size MiB` | `1024` | Tamaño del archivo de prueba |
| `--duration S` | `5` | Segundos por prueba |
| `--runs N` | `1` | Pasadas por prueba (se queda la mejor) |
| `--preset default\|nvme\|macos16k` | `nvme` | Perfil de pruebas |
| `--report` | — | Imprime el informe completo, en el mismo formato que **Copy** |

```text
GlassDiskMark · NVMe SSD · /var/folders/…/T · 1024 MiB · 2.0 s × 1
Read  SEQ1M Q8T1           1416.17 MB/s        1351 IOPS    5915.2 µs
Read  SEQ128K Q32T1        1449.28 MB/s       11057 IOPS    2892.0 µs
Read  RND4K Q32T16          469.30 MB/s      114575 IOPS     558.3 µs
Read  RND4K Q1T1             40.34 MB/s        9848 IOPS     101.5 µs
Write SEQ1M Q8T1           1250.92 MB/s        1193 IOPS    5910.4 µs
Write SEQ128K Q32T1        1303.01 MB/s        9941 IOPS    2847.2 µs
Write RND4K Q32T16           49.22 MB/s       12016 IOPS    4233.4 µs
Write RND4K Q1T1             22.65 MB/s        5529 IOPS     180.2 µs
```

## Cómo mide

1. **Archivo de prueba**: crea un archivo oculto (`.glassdiskmark-<pid>-<uuid>.tmp`) del tamaño elegido, lleno de datos aleatorios generados con `arc4random_buf`, y lo vuelca al disco con `F_FULLFSYNC`. En el disco interno se crea en la carpeta temporal del usuario, porque el volumen del sistema es de solo lectura.
2. **Sin caché**: cada prueba abre el archivo con `F_NOCACHE`, de modo que las lecturas van al disco y no a la memoria.
3. **Concurrencia**: macOS no tiene una E/S asíncrona aprovechable para esto, así que cada petición en vuelo es un hilo con `pread`/`pwrite` bloqueante. Una prueba QxTy usa `Q × Y` hilos, **con un máximo de 64**.
4. **Patrones**: las pruebas secuenciales reparten bloques consecutivos con un contador atómico compartido; las aleatorias eligen posiciones alineadas con un generador SplitMix64 por hilo.
5. **Tiempo**: cada prueba dura el tiempo configurado y se cronometra con `CLOCK_UPTIME_RAW`. En escritura, el tiempo incluye un `F_FULLFSYNC` final para vaciar la caché interna del disco.
6. **Resultado**: bytes transferidos ÷ tiempo, en unidades decimales (1 MB/s = 1 000 000 bytes/s). Con varias pasadas se queda la mejor. La latencia es la media de lo que tarda cada operación.
7. **Barra de nivel**: escala logarítmica (`0,168 + 0,166 · log10(MB/s)`), calibrada para que se llene en la misma proporción que en el programa original.

## Por qué la escritura 4K sale baja en Mac

En un Mac con chip Apple, **RND4K en escritura** da cifras muy por debajo de lo que el mismo tipo de SSD saca en Windows. No es un fallo de medida ni del disco: es cómo trabaja macOS.

macOS gestiona la memoria en **páginas de 16 KB**. Un benchmark escribe sin caché (`F_NOCACHE`) para medir el disco y no la RAM, y en ese modo macOS no puede mandar al disco un trozo de 4 KB suelto: **lee la página de 16 KB entera, la modifica y la vuelve a escribir**. Cada escritura de 4 KB se convierte en una lectura y una escritura de 16 KB.

Medido en un MacBook con SSD de 256 GB (64 hilos, 3 s, contadores del propio disco):

| Bloque | Resultado | El disco **leyó** | El disco escribió |
|---|---|---|---|
| 4 KiB | 16 300 IOPS · 67 MB/s | **927 MB**, en una prueba que solo escribe | 929 MB (~4,6 veces lo pedido) |
| 16 KiB | 78 300 IOPS · 1283 MB/s | ~0 | lo pedido |

Y el perfil completo, 4 KiB frente a 16 KiB, en escritura:

| Prueba | 4 KiB | 16 KiB |
|---|---|---|
| RND Q32T16 | 57 MB/s · 14 000 IOPS | **833 MB/s · 50 900 IOPS** |
| RND Q1T1 | 23 MB/s · latencia 182 µs | **385 MB/s · latencia 38 µs** |

Se descartó que fuera otra cosa: repartir la prueba en 4, 16 o 64 archivos, dar a cada hilo su propio descriptor o usar 128 hilos no mejora el resultado. La única forma de escribir 4 KB directos, como hace Windows, sería escribir en el dispositivo sin pasar por el sistema de archivos, lo que exige permisos de administrador y destruiría los datos del disco.

**En resumen:**
- Para **comparar con resultados de CrystalDiskMark**, usa los perfiles **NVMe SSD** o **Default**, sabiendo que RND4K en escritura saldrá bajo.
- Para **saber cuánto rinde de verdad tu SSD** en aleatorio en el Mac, usa **macOS (16K)**.
- Las lecturas 4K no tienen este problema: macOS sí lee 4 KB sueltos sin caché.
- Al pasar el ratón por una casilla de escritura RND4K, la app muestra esta explicación resumida.

## Antes de usarlo

> [!WARNING]
> **Una ejecución completa puede escribir decenas de GB.** Cada prueba de escritura escribe sin parar durante todo el tiempo de medida (sobrescribiendo el archivo de prueba una y otra vez), así que lo escrito depende de la velocidad del disco, no del tamaño del archivo. Con la configuración por defecto (5 s × 3 pasadas), un SSD de ~1,3 GB/s recibe **unos 40 GB por ejecución**; uno más rápido, bastante más.
>
> Un SSD moderno aguanta cientos de terabytes escritos, así que unas pruebas de vez en cuando no le hacen nada, pero **no conviene ejecutarlo en bucle**, sobre todo en SSD pequeños, muy usados o memorias USB baratas. Para reducirlo, baja las pasadas a 1 o el tiempo de medida en *Settings → Measure Time*.

- Cierra otras apps que usen mucho el disco (descargas, copias de seguridad, máquinas virtuales) o los resultados saldrán más bajos.
- Deja al menos el tamaño del archivo de prueba + 512 MB libres; la app avisa si no hay espacio.
- Los resultados son orientativos y **no son comparables uno a uno** con los de CrystalDiskMark en Windows (ver [Limitaciones](#limitaciones)).

## Limitaciones

- **RND4K Q32T16** usa como máximo 64 peticiones simultáneas en lugar de 512. En la práctica basta para saturar los SSD de Apple.
- **La escritura aleatoria 4K** sale mucho más baja que en Windows por las páginas de 16 KB de macOS (ver [la explicación](#por-qué-la-escritura-4k-sale-baja-en-mac)). El perfil **macOS (16K)** mide el rendimiento aleatorio real.
- La fuente es la del sistema (SF Pro), no Segoe UI.
- La versión Intel solo se ha probado con Rosetta en un Mac con Apple Silicon.
- Discos de red, exFAT o FAT32 pueden no admitir `F_FULLFSYNC`; en ese caso se usa `fsync`.
- Otras tareas que usen el disco a la vez (descargas, copias de seguridad, Spotlight) bajan los resultados.

## Estructura del proyecto

```text
GlassDiskMark/
├── Sources/
│   ├── main.swift         # Arranque: ventana o modo terminal (--cli)
│   ├── Benchmark.swift    # Motor de pruebas: archivo de prueba, hilos, cronometraje
│   ├── Model.swift        # Estado de la app, perfiles, volúmenes, informe de texto
│   ├── Views.swift        # Interfaz SwiftUI y menús
│   ├── DriveInfo.swift    # Modelo del disco físico (IOKit)
│   └── CLI.swift          # Modo terminal
├── Resources/Info.plist
├── tools/make_icon.swift  # Dibuja el icono en todos los tamaños
├── docs/                  # Imágenes del README
└── build.sh               # Compila, empaqueta y firma la .app
```

## Hoja de ruta

- [x] Binario universal (Intel + Apple Silicon).
- [x] Guardar los resultados como imagen.
- [ ] Más perfiles (*Peak Performance*, *Real World Performance*).
- [ ] Datos de prueba solo con ceros, como opción.
- [x] Mostrar el modelo del disco.
- [ ] Mostrar el estado SMART del disco.
- [ ] Temas de color.

## Soporte

Es un **proyecto personal**, publicado tal cual y **sin soporte garantizado**. Las incidencias y propuestas son bienvenidas, pero pueden tardar en atenderse o no atenderse.

## Créditos y aviso

- La interfaz y el formato de las pruebas están **inspirados en [CrystalDiskMark](https://crystalmark.info/)**, de hiyohiyo (Crystal Dew World). GlassDiskMark **no está afiliado, respaldado ni patrocinado** por Crystal Dew World y **no contiene código** de CrystalDiskMark: está escrito desde cero en Swift.
- *CrystalDiskMark*, *AmorphousDiskMark* y el resto de marcas citadas pertenecen a sus respectivos dueños.
- El software se ofrece **sin garantía de ningún tipo** (ver la [licencia](LICENSE)): úsalo bajo tu responsabilidad.

## Licencia

Publicado bajo la [licencia MIT](LICENSE).
