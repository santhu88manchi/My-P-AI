# PA Monorepo Scaffold

This scaffold implements the first coding-stage baseline:

- monorepo layout for Flutter UI + native low-latency core
- C ABI contract for Flutter FFI
- Dart bindings and engine wrapper
- developmental learning scaffold (learn by experience + conversation)
- automatic turn ingestion in native voice pipeline (`STT final -> LLM final`)
- adult-mode policy controls + custom system-instruction hooks
- onboarding/settings UI wiring for per-profile policy controls
- local profile/settings persistence on device
- chat UI event stream console for STT/LLM/TTS runtime events
- per-profile chat/event history persistence on device
- Phase 0 PR-sized execution plan

## Key docs

- `INTERFACES.md`
- `PHASE0_TASKS.md`
- `CHILD_LEARNING_MODEL.md`
- `ADULT_CUSTOMIZATION_POLICY.md`
- `KNOWLEDGE_FILE_FORMAT.md`
- `assets_manifest/knowledge_template_v1.txt`

## Important

- `native_core/src/api/pa_api.cpp` is a stub implementation for wiring and validation.
- Real audio/STT/LLM/TTS implementations are intentionally deferred to Phase 0 PRs 2-7.
