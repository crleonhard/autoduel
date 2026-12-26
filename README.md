# AUTODUEL

Foundation for Godot 4.x. The specifications are in `../AUTODUEL_Implementation_Handoff`; document 13 (addendum) governs where it conflicts with 01–12.

## Tests

    godot --headless --path . -s tests/run_tests.gd
    godot --headless --path . -s tests/run_collision_tests.gd
    godot --headless --path . -s tests/run_weapon_tests.gd
    godot --headless --path . -s tests/run_ai_tests.gd

The tests use a plain script runner in place of GUT, so no addon is needed.

## Not yet done

Battle scenes, input actions, logging, settings, design save/load, map and scenario schemas, and Git initialization. Braking is not calculated because the specifications give no formula. The JSON schemas in `docs/data_schemas` are documentation; `DataManager` checks required fields only, not types or ranges.
