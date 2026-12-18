<p align="center"><a href="https://github.com/otosco/SunMoonDesk"><img src="docs/brand/banner.png" alt="SunMoonDesk - escritorio remoto de baja latencia entre tus PCs" width="100%"></a></p>

# SunMoonDesk

[English](README.md) · [Português](README.pt-BR.md) · **Español**

**Escritorio remoto de baja latencia entre tus PCs — Sunshine + Moonlight + Tailscale**

> Antes llamado **Acesso Remoto**. Es el mismo proyecto, con nombre y aspecto nuevos: si ya lo instalaste, basta con ejecutar el nuevo instalador, que se actualiza encima.

**[Descargar SunMoonDesk-Setup.exe](https://github.com/otosco/SunMoonDesk/releases/latest/download/SunMoonDesk-Setup.exe)** · [Todas las versiones](https://github.com/otosco/SunMoonDesk/releases)

Accede a tus PCs con Windows desde cualquier lugar, con la fluidez de un juego y el inicio de sesión de un AnyDesk: **elige el PC, escribe la contraseña y listo.**

Gratuito, sin licencia y sin servidor de terceros en medio de tu imagen. Por debajo usa programas de código abierto:

| Componente | Función |
|---|---|
| [Sunshine](https://github.com/LizardByte/Sunshine) | Transmite la pantalla de este PC (usa la tarjeta de vídeo: NVIDIA, AMD o Intel) |
| [Moonlight](https://moonlight-stream.org) | Muestra la pantalla del otro PC y envía ratón y teclado |
| [Tailscale](https://tailscale.com) | Crea una red privada y cifrada entre tus PCs, sin abrir puertos en el router |
| [Virtual Display Driver](https://github.com/VirtualDrivers/Virtual-Display-Driver) | Monitor virtual opcional, para usar un PC con el monitor apagado |

### Por qué baja latencia

- **Codificación por hardware en el PC que transmite.** Sunshine usa el codificador de vídeo de la tarjeta gráfica (**NVENC** en NVIDIA, **AMF** en AMD, **Quick Sync** en Intel): cada fotograma se comprime en pocos milisegundos, sin cargar el procesador.
- **Transmisión moderna.** Moonlight también decodifica por hardware y puede usar **H.265 (HEVC)** o **AV1** cuando ambos PCs lo admiten, con hasta **120 FPS** y **4K**.
- **Conexión directa.** Tailscale (WireGuard) intenta conectar los dos PCs **punto a punto**: siempre que el camino directo es posible, ningún servidor intermedio toca tu vídeo (si no se puede, usa un relé, que es más lento).

El programa habla **portugués (Brasil), inglés y español** y elige solo el idioma de tu Windows.

![Ventana de Conectar](docs/img/es/conectar.png)

---

## Antes de empezar

- Windows 10 u 11 (64 bits) con permiso de administrador.
- Una cuenta gratuita de **Tailscale** (puedes entrar con Google, Microsoft o GitHub). **Usa la misma cuenta en todos tus PCs.**

## 1. Instalar (en cada PC)

1. Descarga **`SunMoonDesk-Setup.exe`** desde la [última release](https://github.com/otosco/SunMoonDesk/releases/latest) y haz doble clic.
2. Windows pedirá permiso de administrador: acéptalo.
3. En la ventana de instalación, deja **Monitor virtual** sin marcar, salvo que vayas a usar el PC con el monitor apagado (instala un controlador extra, por eso es una opción avanzada).
4. Haz clic en **Instalar** y sigue los pasos. Cuando lo pida, **inicia sesión en Tailscale**: el navegador se abre solo, y la ventana también muestra el enlace.
5. Elige una **contraseña de acceso** para **este PC** (mínimo 6 caracteres). Es la que escribirás para entrar en él desde otro lugar.
6. La pantalla final muestra el **nombre y la IP de Tailscale de este PC** (con botón **Copiar**). Anótalos.

| Opciones | Progreso |
|---|---|
| ![Opciones de instalación](docs/img/es/instalador-opcoes.png) | ![Progreso de la instalación](docs/img/es/instalador-progresso.png) |

| Contraseña de acceso | Terminado |
|---|---|
| ![Ventana de la contraseña de acceso](docs/img/es/senha.png) | ![Instalación completada](docs/img/es/instalador-final.png) |

> Puedes ejecutar el instalador de nuevo sin miedo: no duplica nada. Ejecutarlo otra vez también es la forma de **actualizar** a una versión nueva. Para cambiar solo la contraseña, usa **Cambiar contraseña de acceso** en la ventana de Conectar (ver abajo).

### "Windows protegió su PC" (SmartScreen)

La primera vez que abras el `.exe`, Windows puede mostrar una pantalla azul **"Windows protegió su PC"**. Ocurre porque el archivo no tiene una firma digital de pago (cuesta cientos de dólares al año), no porque haya algo mal. Para continuar:

1. Haz clic en **Más información**.
2. Haz clic en **Ejecutar de todas formas**.

Si quieres estar seguro de que el archivo es el publicado aquí, comprueba su huella SHA-256. La página de la release muestra el valor esperado. En PowerShell, en la carpeta donde lo descargaste:

```powershell
Get-FileHash .\SunMoonDesk-Setup.exe -Algorithm SHA256
```

El `Hash` que aparece debe ser idéntico al SHA-256 de las notas de la release. Si es distinto, no ejecutes el archivo.

## 2. Conectar

1. Abre **SunMoonDesk** (icono en el Escritorio o en el menú Inicio; abre la ventana de Conectar).
2. Elige el PC en la lista (muestra cuáles están en línea).
3. Escribe la **contraseña de acceso de ese PC** y deja marcado **"Recordar en este PC"**.
4. Haz clic en **Conectar**. Se abre la pantalla del otro PC.

La primera vez se empareja solo, en unos segundos. Las siguientes, basta con elegir el PC y hacer clic en Conectar.

**Atajos durante la conexión (Moonlight):**

| Atajo | Qué hace |
|---|---|
| `Ctrl + Alt + Shift + Q` | Desconectar |
| `Ctrl + Alt + Shift + Z` | Soltar el ratón y el teclado |
| `Ctrl + Alt + Shift + X` | Alternar pantalla completa / ventana |
| `Ctrl + Alt + Shift + S` | Mostrar estadísticas (latencia, FPS) |
| `Ctrl + Alt + Shift + D` | Minimizar la ventana de la conexión |
| `Ctrl + Alt + Shift + V` | Escribir en el otro PC el texto copiado en este PC (pegar) |
| `Ctrl + Alt + Shift + M` | Cambiar el modo del ratón (capturado o control directo) |
| `Ctrl + Alt + Shift + C` | Mostrar/ocultar el cursor de este PC en el modo de ratón para escritorio remoto |
| `Ctrl + Alt + Shift + L` | Bloquear/liberar el ratón dentro de la imagen (requiere "Optimizar ratón para escritorio remoto" en la configuración de Moonlight) |

**Pantallas táctiles (portátil táctil, móvil, tableta):** en modo *trackpad*, desliza para mover el cursor, toque con 1 dedo = clic, mantén 1 dedo y toca con otro = clic derecho, arrastra con 2 dedos = desplazar. En el móvil, un toque con 3 dedos abre el teclado.

Lista oficial completa: [guía de Moonlight](https://github.com/moonlight-stream/moonlight-docs/wiki/Setup-Guide#keyboardmousegamepad-input-options).

### El panel "Este PC"

En la parte inferior de la ventana de Conectar:

- **Este PC**: nombre e IP de Tailscale, con botón **Copiar** (copia `nombre (IP)`, útil para enviar a un amigo).
- **Cambiar contraseña de acceso**: pide permiso de administrador y abre la ventana de contraseña. La contraseña se aplica y se comprueba por ti (tarda hasta un minuto y medio, porque Sunshine se reinicia).
- **Emparejar celular / tableta**: muestra la IP de este PC (o de otro PC de tu red) con código QR y envía el PIN que mostró el Moonlight del móvil (ver "Desde el móvil o la tableta").
- **Aviso de actualización**: cuando sale una versión nueva, aparece un enlace abajo ("Nueva versión X disponible"). Solo consulta la página pública de releases de GitHub; sin internet, no pasa nada.

## 3. Usar con amigos o familia

Cada persona instala en sus propios PCs, con su **propia cuenta de Tailscale** y sus **propias contraseñas**. Entre cuentas distintas los PCs no se ven. Es a propósito.

Para dejar que un amigo acceda a **un** PC tuyo:

1. Entra en [login.tailscale.com/admin/machines](https://login.tailscale.com/admin/machines).
2. En el PC que quieres prestar, haz clic en **⋯ → Share** y envía la invitación a tu amigo.
3. Tu amigo acepta y tu PC aparece en su lista de Conectar.
4. Pásale la **contraseña de acceso** de ese PC.

Solo ve **ese** PC, no el resto de tu red. Para cortar el acceso, quita el uso compartido en el mismo lugar y cambia la contraseña de acceso.

## Desde el móvil o la tableta (iPhone o Android)

1. En el móvil, instala las apps **Tailscale** y **Moonlight** e inicia sesión en Tailscale con la misma cuenta.
2. En Moonlight, toca **+**, escribe la IP del PC (`100.x.x.x`) y toca el PC que aparezca. Moonlight muestra un **PIN de 4 dígitos**.
3. En el PC, abre **Conectar** y haz clic en **Emparejar celular / tableta**. La ventana muestra la IP en letras grandes (con botón **Copiar** y un código QR para leer con la cámara) y te deja elegir a qué PC accederá el móvil. Escribe el PIN y haz clic en **Emparejar**.

![Ventana Emparejar celular / tableta](docs/img/es/parear-celular.png)

Listo: en el móvil, toca el PC para conectar. Esto se hace una sola vez por dispositivo.

> Plan B, sin el programa: en el navegador del móvil abre `https://<IP del PC>:47990/pin`, entra con el usuario **`acesso`** y la contraseña de acceso, y escribe el PIN.

---

## ¿Es seguro?

- **Dos barreras.** Para llegar a tu PC, la persona debe estar en tu red de Tailscale (solo tus dispositivos y quien tú compartas) **y** saber la contraseña de acceso de ese PC.
- **Nada expuesto a internet.** No abre puertos en el router. El panel de Sunshine solo responde al propio PC y a la red de Tailscale (hay una regla en el Firewall de Windows para eso).
- **Todo cifrado.** Tailscale crea un túnel cifrado (WireGuard) directo entre los PCs, y el emparejamiento usa certificados.
- **Contraseña protegida.** La contraseña recordada en Conectar queda cifrada por Windows (DPAPI) y solo se abre en tu usuario. Ningún registro guarda contraseñas.
- **Este repositorio no guarda ningún dato** de quien instala: nombre, IP, cuenta y contraseña quedan solo en los PCs de cada uno. Las capturas de aquí usan nombres e IPs inventados.

**Recomendaciones:** usa una contraseña de acceso distinta de la de Windows, no compartas tu cuenta de Tailscale y cambia la contraseña de acceso si alguien ya no debe entrar.

---

## Problemas comunes

| Síntoma | Qué hacer |
|---|---|
| El PC no aparece en la lista | Debe estar encendido y con sesión en Tailscale con la **misma cuenta** (o compartido contigo). Haz clic en **Actualizar**. |
| "Contraseña incorrecta" | Revisa la contraseña de acceso **del otro PC**. Si la olvidaste, abre Conectar en ese PC y usa **Cambiar contraseña de acceso**. |
| "No pude comunicarme con…" | El otro PC está apagado, sin internet o con Tailscale desconectado (icono de Tailscale junto al reloj). |
| El PC aparece en línea pero no conecta | Su Sunshine no respondió. En el otro PC: ejecuta de nuevo el instalador de SunMoonDesk (abre el firewall para Tailscale y reinicia Sunshine). Si tiene un antivirus con firewall propio, permite Sunshine en él. |
| La solicitud de emparejamiento no aparece / "PC inesperado" (`Found unexpected PC`) | Ocurre cuando el otro PC cambió de identidad (por ejemplo, Sunshine reinstalado o contraseña cambiada con una versión antigua) y Moonlight aún guarda su registro viejo. Desde la v1.3.2 **Conectar lo resuelve solo**: lo detecta, borra solo ese PC de la lista de Moonlight y vuelve a emparejar. Plan B manual: abre Moonlight, haz clic derecho en el PC y elige **Eliminar PC** (Delete PC); luego conecta de nuevo con Conectar. |
| Imagen entrecortada | En Moonlight, ⚙ → baja la **tasa de bits** (p. ej. 10–20 Mbps) o la resolución. |
| Pantalla negra con el monitor apagado | Ejecuta el instalador otra vez, marca **Monitor virtual** (avanzado) e instala. |
| No aparece la ventana del instalador | Ejecuta `Instalar.bat -SemJanela` (del zip) para ver la versión de consola; el registro está en `C:\ProgramData\AcessoRemoto\instalar.log`. |

**Registros (ninguno contiene contraseñas).** Las carpetas de datos conservan a propósito el nombre antiguo `AcessoRemoto`, para que quien instaló antes del cambio de nombre se actualice encima:
- Instalador: `C:\ProgramData\AcessoRemoto\instalar.log`
- Conectar: `%LOCALAPPDATA%\AcessoRemoto\conectar.log`

## Desinstalar

Abre **Configuración → Aplicaciones → Aplicaciones instaladas → SunMoonDesk → Desinstalar**. Una ventana te deja elegir qué quitar:

![Desinstalador](docs/img/es/desinstalador.png)

- **SunMoonDesk** (accesos directos, carpeta del programa, regla de firewall del panel, contraseñas recordadas): siempre.
- **Sunshine**, **Moonlight** y el **monitor virtual** (si está instalado): marcados por defecto.
- **Tailscale**: **sin marcar** por defecto, porque quitarlo corta el acceso remoto (y otros programas tuyos pueden usarlo).

Pide confirmación antes de hacer nada.

---

<details>
<summary>Para quien quiera tocar el código</summary>

- `src/instalar.ps1`: instalador con ventana (winget, servicio, firewall, codificador según la GPU, Tailscale, contraseña de acceso, accesos directos, entrada en "Aplicaciones"). Parámetros: `-SemJanela` (consola), `-MonitorVirtual` / `-SemMonitorVirtual`, `-SenhaAcesso`, `-SoSenha`, `-Idioma pt|en|es`.
- `src/conectar.ps1`: ventana de Conectar (SunMoonDesk) (lista de Tailscale, emparejamiento automático, Moonlight, panel "Este PC", aviso de actualización).
- `src/desinstalar.ps1`: el desinstalador registrado en Aplicaciones de Windows.
- `src/idioma.ps1`: traducciones (`T 'clave'`; tablas pt, en, es). `src/comum.ps1`: funciones compartidas. `src/tema.ps1`: el tema visual (paleta, controles dibujados, cabecera). `src/sunmoondesk.ico`: el icono (imágenes de la marca en `docs/brand`). `src/versao.txt`: el número de versión, en un solo lugar.
- `build.ps1`: genera `dist/SunMoonDesk-Setup.exe` (IExpress, incluido en Windows) y `dist/SunMoonDesk.zip`.
- `tools/testes.ps1`: pruebas (análisis, claves de idioma, funciones puras, ventanas en modo demo, capturas sin datos reales; `-ComBuild` también genera y abre el exe). `tools/gerar-prints.ps1`: rehace `docs/img` a partir de las ventanas reales con datos inventados (`-Demo`).
- Releases: envía una etiqueta `vX.Y.Z` igual a la de `src/versao.txt`; `.github/workflows/release.yml` compila el exe y lo publica con su SHA-256.

Solo PowerShell 5.1 y herramientas que ya vienen con Windows; no hace falta instalar nada para compilar.
</details>

## Licencia

[MIT](LICENSE)
