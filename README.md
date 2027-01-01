# AUTODUEL

Foundation for Godot 4.x. The specifications are in `../AUTODUEL_Implementation_Handoff`; document 13 (addendum) governs where it conflicts with 01–12.

## Tests

    godot --headless --path . -s tests/run_tests.gd
    godot --headless --path . -s tests/run_collision_tests.gd
    godot --headless --path . -s tests/run_field_tests.gd
    godot --headless --path . -s tests/run_weapon_tests.gd
    godot --headless --path . -s tests/run_ai_tests.gd

The tests use a plain script runner in place of GUT, so no addon is needed.

## Balance battles

Hard AI against Hard AI on the real battlefield, with random deployment and sides swapped halfway through each pair of seeds:

    godot --headless --path . -s tests/run_balance.gd -- marauder wasp 100

The arguments are car A, car B, the number of battles (default 100) and the first seed (default 1). A car is a built-in ID, a saved design's ID, or the path to a design `.json` file. The same arguments give the same results.

## Difficulty

H cycles the opponent through Easy, Medium (the default) and Hard, at any time. Armor, damage and dice are the same for both cars; the one exception is that on Easy every opponent shot has its hit chance reduced by 25% (a 60% shot becomes 45%). On Easy and Medium the AI picks its moves as it does on Hard but drives them imprecisely: intensities come out too strong or too weak, and the throttle or steering can drift to a neighboring setting. Easy drifts every time it can, Medium about half the time. A drift past either end of the throttle settings has no effect. A stopped car that means to accelerate or reverse still does, at the gentlest intensity if it would have drifted off that setting. Settings are under `levels` in `data/tuning/ai.json`.

## Weapons

A car fires only one gun a round. Identical weapons on the same facing (or both in the turret) are linked at no cost: they count as one gun, fire together, and are switched and ranked together. The first weapon set to FIRE that gets a shot takes it, and keeps it for all of its attacks that round. When two get a shot at the same moment, priority decides: by default the higher damage x accuracy, added up across linked weapons. In battle, 1-9 toggle Fire/Hold and Shift+1-9 gives a weapon top priority. Choices last until the next battle.

## Workshop

B opens the workshop from the deployment or battle screen. Pick parts and armor, add items to mounts, and save. Built-in cars are never overwritten; saving a changed one makes a copy. Renaming a saved design keeps its file name. Point at a part in an open list to see how it would change the figures at the top right (green is better, red is worse). Escape goes back, and the battle in progress is kept unless a car in it was changed.

## Saved designs

In the game, K saves a copy of your car to `user://designs` (on Windows, `%APPDATA%\Godot\app_userdata\AUTODUEL\designs`). Edit the JSON file, then press L to load it; L starts a new battle. Loaded designs join the V and T choices. A file that is broken or breaks the design rules is skipped and reported on screen. Built-in IDs cannot be reused.

## Not yet done

Battle scenes, input actions, logging, settings, map and scenario schemas, and Git initialization. Braking is not calculated because the specifications give no formula. The JSON schemas in `docs/data_schemas` are documentation; `DataManager` checks required fields only, not types or ranges.
