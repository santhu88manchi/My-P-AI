# External Knowledge File Format

Use this format to import external knowledge into PA at runtime.

## Purpose

Imported knowledge extends the assistant's starter curriculum.
Lookup priority is:

1. user-learned memory
2. imported knowledge file
3. built-in starter curriculum
4. child-style "please teach me" fallback

## File encoding

- UTF-8 text file
- One knowledge record per line
- Optional header line: `PA-KNOWLEDGE-V1`
- Empty lines are ignored
- Lines starting with `#` are comments

## Record format

Each record line must have **4 fields** separated by `|`:

`category|language|keywords_csv|answer`

### Field rules

- `category`:
  free text (example: `math`, `science`, `biology`, `geography`, `general knowledge`)
- `language`:
  `te`, `hi`, `en`, or `*` (wildcard for any language)
- `keywords_csv`:
  comma-separated query keywords/phrases used for matching
- `answer`:
  final response text returned for matched queries

## Important constraints

- `answer` cannot contain `|` or newline
- At least one keyword is required per record
- Invalid lines are skipped
- Import fails if no valid records are found
- New import replaces previously imported records

## Example file

```text
PA-KNOWLEDGE-V1
# category|language|keywords_csv|answer
science|en|speed of light,light speed|The speed of light in vacuum is about 299,792,458 m/s.
math|en|perimeter of square,square perimeter|Perimeter of a square is 4 multiplied by side length.
geography|*|capital of japan,japan capital|The capital of Japan is Tokyo.
biology|hi|human heart,heart function|मानव हृदय रक्त को पूरे शरीर में पंप करता है।
science|te|photosynthesis,plants food|మొక్కలు సూర్యకాంతితో ఆహారం తయారు చేసే ప్రక్రియను ఫోటోసింథసిస్ అంటారు.
```

Ready-to-edit template in repo:

- `/Users/santhoshm/.gemini/antigravity/scratch/My P-AI/pa/assets_manifest/knowledge_template_v1.txt`

## API usage

Import from native API:

- `pa_knowledge_import_file(file_path)`
- `pa_knowledge_clear_imported()`
- `pa_knowledge_get_imported_count(out_count)`

In Flutter wrapper (`PaEngine`):

- `importKnowledgeFile(path)`
- `clearImportedKnowledge()`
- `importedKnowledgeCount()`
