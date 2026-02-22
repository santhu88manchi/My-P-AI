# Child-like Learning Model

PA learns like a human child through ongoing interaction, not static world knowledge.

## Principles
- Experience-first: each completed turn is a learnable experience.
- Correction-first: explicit user corrections outrank prior assumptions.
- Honesty-first: unknown facts are acknowledged, never invented.
- Safety-first: three laws + honesty remain hard constraints.
- Customization-first: adult mode and custom system instructions shape behavior per profile.

## Runtime loop
1. User asks or teaches something.
2. PA answers with best effort.
3. Native voice pipeline auto-ingests the turn after `STT final -> LLM final`.
4. Future prompts query `pa_learning_get_hint(...)` for relevant past experience.
5. If user corrects PA, `user_feedback` is raised and future retrieval confidence improves.

## Current scaffold status
- In-memory experience store implemented in `native_core/src/learning`.
- Auto-ingestion wired through `native_core/src/pipeline/voice_pipeline.*` and `native_core/src/api/pa_api.cpp`.
- FFI methods exposed through `PaEngine` (useful for explicit corrections/testing).
- Persistence and full retrieval ranking are part of follow-up PRs.
