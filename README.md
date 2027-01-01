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

### Claude Code

macOS or Linux:

```bash
git clone https://github.com/ADU773/character-movement-skill.git
mkdir -p ~/.claude/skills
cp -r character-movement-skill/character-movement ~/.claude/skills/
```

Windows (PowerShell):

```powershell
git clone https://github.com/ADU773/character-movement-skill.git
New-Item -ItemType Directory -Force "$HOME\.claude\skills"
Copy-Item -Recurse -Force character-movement-skill\character-movement "$HOME\.claude\skills\"
```

Start a new Claude Code session, then type `/character-movement` or just describe what you want.

To install it for one project only, copy the folder into that project's `.claude/skills/` instead.

To update, run `git pull` inside `character-movement-skill`, then run the copy command again from the folder above it.

### Other models

Paste the contents of [`character-movement/SKILL.md`](character-movement/SKILL.md) and the guide for your engine into the model's instructions, and give it the scripts for that engine.

## Use

Ask for what you want, for example: "My character feels floaty and its feet slide, fix it."
