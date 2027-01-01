# character-movement

An agent skill that helps Claude and other models build game character movement that feels fast, responsive and grounded, in Unity, Unreal, Roblox, Godot, three.js or a custom engine.

It covers 15 techniques: gait, foot locking, counter rotation, overlapping action, additive lean, stride warping, anticipation, hang time, landing recovery, motion warping, surface normal, hand IK, initialisation, kinetic chain and active ragdoll.

## What's inside

| | |
|---|---|
| [`SKILL.md`](character-movement/SKILL.md) | The 15 techniques, in any engine |
| [`references/`](character-movement/references) | A guide each for [Unity](character-movement/references/unity.md), [Roblox](character-movement/references/roblox.md), [Godot](character-movement/references/godot.md) and [Unreal](character-movement/references/unreal.md) |
| [`assets/`](character-movement/assets) | Scripts for each engine |

How far the scripts have been tested:

| Engine | Status |
|---|---|
| Godot | Run in Godot 4.8 on a test rig |
| Unity | Compiled against Unity 2021.3, not run in the Editor |
| Roblox | Type checked, maths run on a simulated rig, not run in Studio |
| Unreal | Not compiled yet |

## Install

**Claude Code:** copy the `character-movement` folder into `~/.claude/skills/` (all projects) or `.claude/skills/` (one project).

**Other models:** paste the contents of [`character-movement/SKILL.md`](character-movement/SKILL.md) and the guide for your engine into the model's instructions, and give it the scripts for that engine.

## Use

Ask for what you want, for example: "My character feels floaty and its feet slide, fix it."
