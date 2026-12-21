# Changelog

## 1.12

### Features

- Detect taps, double taps and holds with `gestures.button`. Use `input.frame_ms` and `input.both_edges` to catch quick presses between polls without counting the same press twice. [#3](https://github.com/Scheigster/Palworld-SLib/pull/3)
- Read the local player's active input device with `input.gamepad` and their controller sprint setting with `input.dash_hold`. Changes take effect without restarting the mod. [#3](https://github.com/Scheigster/Palworld-SLib/pull/3)
- Show Palworld's native button prompts with `input.bind` and `input.keycap`. The latter keeps the text label visible when an icon is unavailable. `input.stick_texture` follows Palworld's Xbox or DualSense icon set for L3. [#3](https://github.com/Scheigster/Palworld-SLib/pull/3)

### License

- SLib 1.12 uses the [Palworld Mod License 1.0](https://github.com/Scheigster/Palworld-SLib/blob/928d216c25679b2f90bda16f88a664e2b173dc98/LICENSE). [SLib 1.11](https://github.com/Scheigster/Palworld-SLib/blob/v1.11/LICENSE) and the bundled `json.lua` remain under MIT.
