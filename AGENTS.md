# PalworldSLib

A shared Lua 5.4 library for Palworld mods running on UE4SS 4. See [README.md](README.md).

## Repository Language

Write all repository content in English, including source code, comments, documentation, README files, and configuration prose. This repository rule takes precedence over general language guidance for written artifacts. Internationalization resources and localized user-facing strings may retain their target languages.

- Keep modules in `Scripts/SLib/` compatible with Lua 5.4 and testable outside UE4SS.
- Call the engine on the GameThread and defer actions from hooks. A failed read cannot establish that a slot is empty.
- Run targeted tests from the repository root with `python -m pytest -q tests`.
- For in-game tests (UEBridge), follow the shared procedure in [PalworldMods live tests](../PalworldMods/docs/LIVE_TESTS.md). The shared engine lives in `../PalworldMods/tools/live_test/`. Keep the procedure there.
