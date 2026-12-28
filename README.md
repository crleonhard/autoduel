# AUTODUEL

Foundation for Godot 4.x. The specifications are in `../AUTODUEL_Implementation_Handoff`; document 13 (addendum) governs where it conflicts with 01–12.

## Tests

    godot --headless --path . -s tests/run_tests.gd
    godot --headless --path . -s tests/run_collision_tests.gd
    godot --headless --path . -s tests/run_field_tests.gd
    godot --headless --path . -s tests/run_weapon_tests.gd
    godot --headless --path . -s tests/run_ai_tests.gd

The tests use a plain script runner in place of GUT, so no addon is needed.

## Workshop

B opens the workshop from the deployment or battle screen. Pick parts and armor, add items to mounts, and save. Built-in cars are never overwritten; saving a changed one makes a copy. Renaming a saved design keeps its file name. Escape goes back, and the battle in progress is kept unless a car in it was changed.

## Saved designs

In the game, K saves a copy of your car to `user://designs` (on Windows, `%APPDATA%\Godot\app_userdata\AUTODUEL\designs`). Edit the JSON file, then press L to load it; L starts a new battle. Loaded designs join the V and T choices. A file that is broken or breaks the design rules is skipped and reported on screen. Built-in IDs cannot be reused.

## Not yet done

Battle scenes, input actions, logging, settings, map and scenario schemas, and Git initialization. Braking is not calculated because the specifications give no formula. The JSON schemas in `docs/data_schemas` are documentation; `DataManager` checks required fields only, not types or ranges.
