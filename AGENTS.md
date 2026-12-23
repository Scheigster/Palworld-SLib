# SLib

Read the master AGENTS.md first. Look in `PALWORLD_MODS_ROOT`, then `../..` under `MyMods` or a sibling `../Palworld-Mods`. If unavailable, use the [shared rules](https://github.com/Scheigster/Palworld-Mods/blob/main/AGENTS.md), including the [live test procedure](https://github.com/Scheigster/Palworld-Mods/blob/main/docs/LIVE_TESTS.md).

This dependency is internal to the workspace. Check consumers before changing a shared contract. Keep gameplay decisions in the consuming mod. A failed slot read never proves emptiness. Revalidate identities after deferred actions.
