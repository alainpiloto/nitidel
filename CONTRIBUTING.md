# Contribuir

¡Gracias por tu interés en contribuir a este proyecto!

> **Mantenimiento:** por ahora este proyecto es mantenido por una sola persona (`@alainpiloto`). Las revisiones pueden tardar y solo se aceptarán cambios alineados con el alcance y la simplicidad de la aplicación; por eso conviene abrir un issue antes de trabajar en cambios grandes.

## Requisitos de desarrollo

- macOS 14 o posterior
- Mac con Apple Silicon (`arm64`)
- Command Line Tools de Xcode (`xcode-select --install`)

## Compilación y verificación local

```bash
swift build -c release
.build/release/Nitidel --selftest /tmp/sstest
```

El `--selftest` no requiere permisos de Grabación de pantalla ni de Accesibilidad y valida el renderizado de herramientas, OCR, ocultación de datos sensibles, edición y unión de capturas con desplazamiento.

Para empaquetar la aplicación localmente (con firma ad hoc si no tienes certificado de Apple):

```bash
./build.sh
```

## Principios técnicos del proyecto

- **Cero dependencias de terceros:** la aplicación usa exclusivamente frameworks públicos del SDK de Apple (`AppKit`, `ScreenCaptureKit`, `Vision`, `CoreGraphics`, `CoreImage`, `Carbon.HIToolbox`, `ApplicationServices`, `ServiceManagement`, `UniformTypeIdentifiers`).
- **Sin APIs privadas de macOS:** no se permiten símbolos ni frameworks privados.
- **Privacidad y limpieza:** no incluyas datos personales, credenciales, tokens ni certificados reales en el código, comentarios o pruebas.

## Flujo de contribución

1. Antes de implementar cambios grandes o nuevas funciones, abre un issue para comentar el enfoque.
2. Haz fork del repositorio y crea una rama desde `main`.
3. Mantén el estilo del código existente y añade o ajusta pruebas en el self-test si modificas comportamiento relevante.
4. Verifica que `swift build -c release` y `.build/release/Nitidel --selftest /tmp/sstest` pasan sin errores.
5. Actualiza [README.md](README.md) si el cambio afecta a usuarios, atajos o requisitos.
6. Abre un Pull Request describiendo claramente qué cambia y cómo se ha probado.

## Licencia de las contribuciones

De acuerdo con la sección 5 de [LICENSE](LICENSE), cualquier contribución enviada intencionalmente para su inclusión en este proyecto se realiza bajo los términos de la licencia **Apache License 2.0**, sin términos ni condiciones adicionales.
