<div align="center">

<img src="QuizApp/Assets.xcassets/AppIcon.appiconset/icon_256.png" width="128" alt="QuizApp icon" />

# QuizApp

**Quizzes de programación nativos para macOS, con generación y feedback por IA.**

![Swift](https://img.shields.io/badge/Swift-5-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-blue?logo=swift&logoColor=white)
![macOS](https://img.shields.io/badge/macOS-27%2B-000000?logo=apple&logoColor=white)

</div>

---

## ✨ Features

- 📚 **Biblioteca compartida con la PWA** — los quizzes viven como JSON en `quizzes/` del repo [quizzes-pwa](https://github.com/ZaphCode/quizzes-pwa) (puedes elegir otra carpeta en Settings), con su formato en `SCHEMA.md`. El botón de la nube sube tus cambios a GitHub y la PWA se actualiza.
- 🧠 **Tipos de pregunta** — opción única, opción múltiple, **code-fix** (corrige código, validado con checks `contains` / `regex`) y **open** (respuesta escrita en inglés, calificada por IA con feedback de contenido y de inglés).
- ⏱️ **Modos de examen** — sin timer, timer global o por pregunta; modo *exam* o *practice* con feedback inmediato.
- 🎯 **Repaso inteligente** — filtra por preguntas nuevas, vistas o falladas.
- 🤖 **IA integrada** — genera packs de preguntas y recibe feedback conversacional sobre tus resultados (vía agente ACP configurable).
- 📊 **Resultados y diff** — revisa tus respuestas, compara código y exporta resultados.
- ⌨️ **Keyboard-first** — atajos para todo (`⌘R`, `Esc`, …).

## 🚀 Empezar

```bash
git clone https://github.com/ZaphCode/quiz-app.git
open quiz-app/QuizApp.xcodeproj
```

Compila y corre con `⌘R` en Xcode. La app carga automáticamente `~/Development/react/quizzes-pwa/quizzes`; si no existe, te pide elegir una carpeta.

## 🗂️ Estructura

```
QuizApp/
├── AI/      # Conexión ACP, prompts, generación de packs y uso
├── Logic/   # Calificación, validación, sesiones, diff, exportación
├── Model/   # Modelos Codable (Quiz, Question, Session…)
├── Store/   # Biblioteca y persistencia
└── Views/   # Pantallas SwiftUI y componentes
```

## 📝 Formato de quiz (ejemplo)

```json
{
  "title": "Swift básico",
  "questions": [
    {
      "type": "single",
      "prompt": "¿Qué palabra clave declara una constante?",
      "options": [{ "id": "a", "text": "let" }, { "id": "b", "text": "var" }],
      "answer": ["a"]
    }
  ]
}
```

## 📄 Licencia

MIT © Omar Urquidez
