# Changelog

## v1.3.0 (build 5) — 2026-12-25

- Los quizzes ahora viven solo en el repo de la PWA (`quizzes-pwa/quizzes`): las dos apps leen la misma carpeta. El cambio es automático.
- Nuevo botón en la pantalla principal para publicar los quizzes creados, editados o borrados: hace commit y push, y la PWA se actualiza.

## v1.2.0 (build 4) — 2026-12-25

- Nuevo modelo local de Apple (Foundation Models): crea quizzes, da feedback y califica respuestas escritas sin conexión y sin cuota.
- Settings → AI: elige un modelo para feedback y calificación y otro para crear quizzes, entre el de Apple y los del agente ACP.
- Los menús de modelo de cada pantalla ahora cambian esos mismos ajustes.
- Velocidad de cada respuesta visible junto al feedback (tiempo, primer token, tokens/s) y al crear un quiz con el modelo local.
- La app funciona sin agente ACP si la Mac tiene Apple Intelligence.

## v1.1.1 (build 3) — 2026-12-21

- Vuelve a detectar Antigravity 1.5.32 de Zed (nuevo ejecutable y argumentos ACP).
- El nivel de razonamiento configurado se aplica de nuevo.
- El indicador de cuota entiende el nuevo formato de `/usage`.

## v1.1.0 (build 2) — 2026-12-06

- Los quizzes ahora viven en `quizzes/` dentro de este repo (carpeta por defecto; migra desde `dev-technical-practice`).
- Nuevo tipo de pregunta `open`: respuesta escrita en inglés, calificada por el agente (veredicto, puntaje, feedback de contenido y de inglés, versión mejorada).
- Pack `go-written-explanations.json` para practicar explicaciones de código Go.
- Número de versión visible en la ventana principal y en Settings.
- `make install` / `make version`.

## v1.0 (build 1)

- Versión inicial: quizzes single / multiple / code-fix, timers, generación y feedback con IA.
