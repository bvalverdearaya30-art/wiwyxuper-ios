# WiwyXuper iOS 2.0.7

Proyecto iOS para iPhone con el catálogo completo del PC: **4953 canales**, **5704 opciones**, **91 países**.

No necesitas compilar en tu PC. GitHub Actions compila un **IPA sin firmar** en macOS y tú lo instalas con **SideStore** o **LiveContainer**, que lo firman con tu Apple ID.

## Pasos para recibir el IPA

1. Crea un repositorio **vacío** en GitHub (sin README ni .gitignore).
2. Copia la URL del repo, por ejemplo `https://github.com/TU_USUARIO/wiwyxuper-ios.git`.
3. Ejecuta `Publicar.cmd` desde esta carpeta y pega esa URL cuando te la pida.
4. Si Git te pide credenciales, usa tu usuario de GitHub y un **Personal Access Token** con permiso `repo`.
5. Entra al repo en GitHub → pestaña **Actions** → espera el workflow **Build WiwyXuper unsigned IPA**.
6. Al terminar, descarga el artefacto `WiwyXuper_2.0.7_unsigned_ipa`.
7. Extrae el ZIP, obtén `WiwyXuper_2.0.7_unsigned.ipa` y ábrelo con **SideStore** o impórtalo en **LiveContainer**.

## Qué incluye

- Catálogo embebido `all-catalog.json` con las mismas fuentes y canales del PC.
- Pantallas: Países, Deportes, Favoritos, Buscar y Ajustes.
- Resolución de `notyitan:` y `cristal:` al abrir cada canal.
- Proxy HLS local que inyecta `Content-Auth`, `Content-License`, `User-Agent`, `App`, `App-Version` y `X-Buffer`.
- Prefetch del canal al enfocarlo, igual que la mejora de webOS.
- Reproductor nativo `AVPlayer`.

## Notas

- El IPA generado por Actions **no está firmado**; SideStore/LiveContainer lo firman.
- El bundle ID es `com.wiwyxuper.deportivos`.
- Versión `2.0.7`.
- No se modificó el APK original.
