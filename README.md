# Nitidel

App de capturas para macOS (barra de menús), escrita desde cero en Swift/AppKit + ScreenCaptureKit + Vision.

## Instalar

```bash
./build.sh --install
```

Compila, firma con tu certificado *Developer ID Application* (o *Apple Development* si no lo hay), crea `build/Nitidel.app` y `build/Nitidel.zip`, lo copia a `~/Applications` y lo abre.

**Primera vez:** activa *Ajustes del Sistema › Privacidad y seguridad › Grabación de pantalla y audio del sistema › Nitidel* y vuelve a abrir la app.

### En otro Mac

Requisitos: macOS 14 o posterior y Apple Silicon (M1 o más nuevo); la app se compila solo para arm64.

**Opción 1 — compilar allí** (necesita las Command Line Tools de Xcode):

```bash
git clone https://github.com/alainpiloto/nitidel.git && cd nitidel && ./build.sh --install
```

Sin un certificado *Developer ID Application* o *Apple Development* en ese Mac se firma ad hoc: funciona igual, pero cada recompilación pide de nuevo el permiso de Grabación de pantalla.

**Opción 2 — descargar el Release:** baja el `.zip` de la última versión en [Releases](https://github.com/alainpiloto/nitidel/releases) o con `gh`:

```bash
gh release download --repo alainpiloto/nitidel --pattern "*.zip" --clobber
```

Descomprímelo y mueve la app a Aplicaciones (sustituyendo la anterior al actualizar). Está firmada con Developer ID y notarizada por Apple, así que se abre con doble clic.

En ambos casos hay que volver a activar Grabación de pantalla (y Accesibilidad si usas el auto-scroll) en ese Mac.

### Publicar una actualización (mantenedores)

Cada cambio que quieras tener en otros Macs sigue estos pasos:

1. Sube la versión en `Resources/Info.plist`: `CFBundleShortVersionString` (`1.0.0` → `1.0.1` arreglos, `1.1.0` funciones nuevas) y `CFBundleVersion` (+1).
2. Commit y `git push`.
3. `./build.sh --release`

El script se niega si hay cambios sin commitear, si `main` no está subido, si esa versión ya existe o si falta la firma Developer ID o las credenciales de notarización. Si pasa, compila, ejecuta el self-test, notariza la app con Apple y crea el Release `v<versión>` con el `.zip` y la lista de commits desde la versión anterior. La versión aparece en *Acerca de Nitidel*, así puedes comprobar qué tiene cada Mac.

### Firma y notarización

Para que la app se abra en cualquier Mac sin avisos de Gatekeeper, los Releases se firman con Developer ID y Apple los notariza. Se configura una vez en el Mac que publica, con una cuenta del Apple Developer Program:

1. Crea el certificado: *Xcode › Settings › Accounts* › tu Apple ID › **Manage Certificates** › **+** › **Developer ID Application**. Solo puede crearlo el titular de la cuenta.
2. Crea una contraseña de app en [account.apple.com](https://account.apple.com) › *Inicio de sesión y seguridad › Contraseñas de app*.
3. Guarda las credenciales en el llavero (pide la contraseña de app):

```bash
xcrun notarytool store-credentials nitidel-notary --apple-id <tu Apple ID> --team-id <tu Team ID>
```

`./build.sh --notarize` compila, firma y notariza sin publicar: sirve para probar la configuración. Al pasar de *Apple Development* a *Developer ID* cambia la firma, así que macOS pide una vez más el permiso de Grabación de pantalla (y el de Accesibilidad).

## Atajos globales (⌃⇧ + número)

| Atajo | Acción |
|---|---|
| ⌃⇧1 | Capturar un área o una ventana (clic en una ventana = captura limpia con fondo bonito) |
| ⌃⇧2 | Pantalla completa (la del ratón) |
| ⌃⇧3 | Ventana activa |
| ⌃⇧4 | Copiar texto de un área (OCR, español + inglés) |
| ⌃⇧5 | Repetir la última área |
| ⌃⇧6 | Fijar un área en pantalla (siempre visible) |
| ⌃⇧7 | Selector de color (copia `#RRGGBB`) |
| ⌃⇧8 | Pantalla completa con 3 s de retardo |
| ⌃⇧9 | Captura con desplazamiento (scroll) |

Mientras seleccionas: lupa con píxel y color, `⏎` pantalla completa, `C` copia el color, `Mayús` área cuadrada, `Esc` cancela.

También funcionan por URL: `open nitidel://area` (`fullscreen`, `window`, `ocr`, `repeat`, `pin`, `color`, `delayed`, `scroll`).

### Captura con desplazamiento

1. Pulsa ⌃⇧9 y arrastra solo sobre el contenido que se desplaza, sin barras laterales ni de herramientas.
2. Desplázate hacia abajo con el trackpad o la rueda. El panel muestra cuánto llevas.
   - También puedes pulsar **Auto-scroll** (`A`): baja solo y termina al llegar al final. Necesita activar Nitidel en *Privacidad y seguridad › Accesibilidad*.
3. Pulsa **Listo** (`⏎`) y la imagen larga se abre en el editor. `Esc` cancela.

Los fotogramas se unen detectando el desplazamiento exacto. Las barras fijas de arriba y abajo (cabeceras y pies de página) no se repiten. Si te desplazas demasiado rápido, el panel te avisa para que vuelvas un poco atrás.

## Editor

Herramientas (tecla): `V` mover · `A` flecha · `R` rectángulo · `O` óvalo · `L` línea · `H` resaltador · `F` mano alzada · `T` texto · `B` ocultar · `N` pasos numerados · `S` foco · `X` recortar.
`1–4` grosor · `Mayús` ángulos de 45° / proporciones cuadradas · `⌫` borra lo seleccionado · flechas mueven 1 px (Mayús 10 px).

Con `V` (mover) eliges anotaciones con clic, `Mayús` + clic suma o quita una, y arrastrar sobre el fondo selecciona con un recuadro. Con una sola seleccionada aparecen tiradores: arrastra las esquinas o los lados para redimensionarla o deformarla (`Mayús` mantiene la proporción), y los extremos de flechas y líneas para cambiar su dirección. El texto y los pasos numerados se escalan en proporción. `⌥` + arrastrar duplica. Clic derecho sobre cualquier anotación abre un menú con estas acciones, color y grosor.

| Atajo (con algo seleccionado) | Acción |
|---|---|
| ⌘C / ⌘X / ⌘V | Copiar, cortar y pegar anotaciones (⌘C sin selección copia la imagen) |
| ⌘A | Seleccionar todas las anotaciones |
| ⌫ | Eliminar lo seleccionado |
| ⌘D | Duplicar |
| ⌘ + flechas | Redimensionar 1 px (Mayús 10 px) |
| ⌘] / ⌘[ | Traer adelante / enviar atrás (con ⌥: al frente / al fondo) |
| ⇧H / ⇧V / ⇧R | Voltear horizontal / vertical / girar 90° |
| Tab / ⇧Tab | Seleccionar la anotación siguiente / anterior |

| Atajo | Acción |
|---|---|
| Esc / ⏎ | Copiar y cerrar (y guardar si el autoguardado está activo) |
| ⌘C | Copiar |
| ⌘S / ⇧⌘S | Guardar / Guardar como (PNG o JPG) |
| ⌘T | Copiar el texto de la captura |
| ⌘R | **Ocultar datos sensibles** con bloques opacos: emails, teléfonos, IBAN, tokens/API keys e IPs |
| ⌘B | Fondo degradado con sombra para compartir (7 estilos) |
| ⌘P | Fijar en pantalla |
| ⌘Z / ⇧⌘Z | Deshacer / rehacer |
| ⌘ + arrastrar | Arrastrar la imagen a Slack, Mail, Finder… |

Imagen fijada: arrastra para moverla, rueda para zoom, ⌥ + rueda para la opacidad, doble clic o Esc para cerrarla, clic derecho para el menú.

## Menú de la barra

Recientes con miniaturas, abrir imagen del portapapeles o de un archivo, carpeta de capturas y preferencias: autoguardado (en `~/Pictures/Nitidel`, con nombre `Captura AAAA-MM-DD a las HH.MM.SS.png`), comportamiento de Esc, fondo en capturas de ventana, sonido, abrir al iniciar sesión y carpeta de destino.

## Desarrollo

```bash
swift build -c release && .build/release/Nitidel --selftest /tmp/sstest
```

El self-test dibuja todas las herramientas, el OCR y la ocultación de datos sobre una imagen sintética, renderiza la ventana del editor y simula una captura con desplazamiento (pasos irregulares, cabecera y pie fijos) comparando el resultado píxel a píxel, además de leer y ocultar emails en una captura de 30 000 px de alto. No necesita permisos. `build.sh` lo ejecuta en cada compilación y se detiene si falla.

Pendiente: captura con desplazamiento hacia arriba, regla de medición y subida a la nube.

## Contribuir

Las sugerencias, reportes de errores y pull requests son bienvenidos. Consulta [CONTRIBUTING.md](CONTRIBUTING.md) para ver cómo compilar, probar y enviar cambios, y [SECURITY.md](SECURITY.md) para reportar vulnerabilidades de seguridad.

## Licencia

Este proyecto se distribuye bajo la licencia **Apache License 2.0**. Consulta [LICENSE](LICENSE) y [NOTICE](NOTICE) para más información.
