# PalworldSLib

## Repository Language

Write all repository content in English, including source code, comments, documentation, README files, and configuration prose. This repository rule takes precedence over general language guidance for written artifacts. Internationalization resources and localized user-facing strings may retain their target languages.


Bibliothèque commune Lua 5.4 pour mods Palworld sous UE4SS 4 (voir [README.md](README.md)).

- Garder les modules de `Scripts/SLib/` compatibles Lua 5.4 et testables hors UE4SS.
- Appeler le moteur sur le GameThread et différer les actions depuis les hooks ; ne jamais traiter une lecture échouée comme une case vide.
- Tests ciblés depuis la racine avec `python -m pytest -q tests`.
- Essais en jeu (UEBridge) : suivre la procédure commune dans [`../PalworldMods/docs/LIVE_TESTS.md`](../PalworldMods/docs/LIVE_TESTS.md) (moteur partagé dans `../PalworldMods/tools/live_test/`). Ne pas dupliquer cette procédure ici.
