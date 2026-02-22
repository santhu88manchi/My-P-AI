# Adult Customization Policy

This app is designed for adults (18+) and supports explicit NSFW conversation in adult mode.

## What is customizable
- Adult mode on/off per profile.
- Custom system instructions to shape tone, roleplay style, and boundaries.
- Learning loop that adapts from user corrections and conversation history.

## Minimal hard floor
- No sexual content involving minors.
- No non-consensual or exploitative sexual content.
- No illegal sexual exploitation content.

## Runtime hooks
- `pa_policy_set_adult_mode(...)`
- `pa_policy_set_custom_system_instructions(...)`
- `pa_policy_clear_custom_system_instructions(...)`
