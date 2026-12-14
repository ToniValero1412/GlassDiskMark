# GlassDiskMark en Windows (pendiente)

Estado: el motor de pruebas y el modo terminal compilan para Windows y tienen su E/S propia
(`FILE_FLAG_NO_BUFFERING`, `FlushFileBuffers`, un handle por hilo), pero **todavía no se han
probado en un Windows real**. La interfaz gráfica está por hacer.

## Compilar y probar

1. Instala Swift 6 para Windows (incluye Visual Studio Build Tools si no los tienes):

   ```powershell
   winget install --id Swift.Toolchain -e
   ```

   o sigue <https://www.swift.org/install/windows/>. Abre después una terminal nueva.

2. Compila y lanza las pruebas del motor:

   ```powershell
   git clone https://github.com/ToniValero1412/GlassDiskMark.git
   cd GlassDiskMark
   git switch multiplataforma
   swift build -c release --product glassdiskmark-cli
   swift test
   ```

3. Medida corta en el disco del sistema (escribe poco: 256 MiB, 1 s por prueba):

   ```powershell
   .build\release\glassdiskmark-cli.exe --size 256 --duration 1 --report
   ```

   O en otro disco: `--dir D:\`.

## Qué falta

- [ ] Probar el motor en Windows real y comparar con CrystalDiskMark (mismos perfiles).
- [ ] Modelo del disco: `DeviceIoControl` con `IOCTL_STORAGE_QUERY_PROPERTY` (hoy `DriveInfo.forPath` devuelve nil).
- [ ] Lista de unidades para la ventana: `GetLogicalDriveStringsW` + `GetDiskFreeSpaceExW` + `GetVolumeInformationW`.
- [ ] Interfaz: WinUI 3 con las librerías Swift de WinRT (swift-winrt), en `Sources/GlassDiskMarkWindows`.
- [ ] E/S solapada (`FILE_FLAG_OVERLAPPED` + IOCP) para tener colas reales de 32 peticiones sin un hilo por petición.
- [ ] Empaquetado: `.zip` con el `.exe` y las DLL de Swift, o instalador.
