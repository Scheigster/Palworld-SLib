# Palworld-SLib

A shared Lua 5.4 library for Palworld mods running on UE4SS 4. See [README.md](README.md).

## Repository Language

Write repository and GitHub content in English, including code, comments, configuration, READMEs, docs, commits, issues, labels, milestones, pull requests, reviews, discussions and release notes. Keep localized resources and player-facing translations in their target languages. Reply to the user in French.

Follow the [commit and release policy](https://github.com/Scheigster/Palworld-Mods/blob/main/docs/RELEASES.md). Use English Conventional Commits with an imperative title of at most 72 characters. Before publication, prepare separate technical and player drafts and wait for approval of both texts for the exact revision and version.

For issue creation, substantial revision or triage, follow the shared issue-writing guide with English prose and headings ("User impact" and "Acceptance criteria"). Keep attribution, type, readiness and priority conventions. Preserve quoted evidence and third-party authorship.

- Keep modules in `Scripts/SLib/` compatible with Lua 5.4 and testable outside UE4SS.
- Call the engine on the GameThread and defer actions from hooks. A failed read cannot establish that a slot is empty.
- Run targeted tests from the repository root with `python -m pytest -q tests`.
- For in-game tests (UEBridge), follow the shared procedure in [Palworld-Mods live tests](https://github.com/Scheigster/Palworld-Mods/blob/main/docs/LIVE_TESTS.md). The shared engine lives in `../../tools/live_test/` in the workspace. Keep the procedure there.
