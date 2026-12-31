# linkmap

Semantic link map of FoodSavr's data sources: each source (API, dump,
database, pipeline, fixture), where it lives in code, and the semantic
links (join keys) between them.

- Data: [linkmap.json](linkmap.json)
- Managed through the unified CLI: `./foodsavr work linkmap ...`

## Usage

From the repo root:

```sh
./foodsavr work linkmap list                  # all sources and links
./foodsavr work linkmap show open_food_facts  # one entry, pretty JSON
./foodsavr work linkmap links open_prices     # links touching a source
./foodsavr work linkmap validate              # referential integrity check
./foodsavr work linkmap add-source <id> <kind> [key=value ...]   # dry-run unless --apply
./foodsavr work linkmap add-link <id> <from> <to> <via> [semantics=...]  # dry-run unless --apply
./foodsavr work linkmap remove <id>           # dry-run unless --apply
```

Mutating subcommands follow the CLI's global convention: they preview the
change and require `--apply` (or `--yes`) to write.
