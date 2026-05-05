# Echo — model import slot

Drop GLB/GLTF files in this directory and the game uses them in place of the
procedural placeholders. Missing files cost nothing — the game falls back to
its built-in mesh. The lookup is implemented in `scripts/model_loader.gd`.

## File format

- **Extension**: `.glb` (preferred) or `.gltf`. Other formats are not loaded.
- **Scene**: a single root Node3D containing your mesh and (optionally) skeleton + AnimationPlayer.
- **Tested DCC tools**: Blender 3.x+ "glTF 2.0" exporter with default settings.

## Slots

| File name | Replaces |
| --- | --- |
| `villager_<lowercase_name>.glb` | One specific villager's body |
| `villager_default.glb` | All villagers without a per-name file |
| `house_<index>.glb` | House at the given index (0..11) |
| `house_default.glb` | All houses without a per-index file |
| `car.glb` | All vehicles |
| `streetlight.glb` | All streetlights |
| `tree.glb` | Decorative trees |

`<lowercase_name>` is the villager's name lowercased — e.g. `villager_greta.glb`.
Roster: `greta, bram, astrid, aldric, nora, mara, theo, jude, lila, owen, pia, cal`.

## Origin and orientation

The loaded mesh is parented under an existing `visual_root` Node3D, so the
parent already handles position and rotation. Author your model with:

| Slot | Origin (model space) | Forward | Approx scale |
| --- | --- | --- | --- |
| Villagers | At the floor, between the feet. | `-Z` | ~1.7m tall |
| Houses | At the ground in front of the doorway. | `-Z` (toward the street) | 7m wide × 6m deep × 2.7m tall |
| Cars | Centre of the chassis on the ground. | `-Z` (driving direction) | 1.8m wide × 4.0m long × 1.6m tall |
| Streetlights | At the base of the pole. | n/a | 4.5m tall |
| Trees | At the base of the trunk. | n/a | 3m–4m tall |

Models that do not match these conventions still load, they just look misaligned
relative to colliders, lights, and AI anchors.

## Materials and customization

Imported villager meshes use whatever materials they ship with — the runtime
character customizer (skin / hair / shirt color) only affects procedural bodies.
If you want recoloring on a custom mesh, expose those colors as material
parameters in your DCC tool.

## Animations

Echo drives a single AnimationPlayer per villager. To get animated villagers,
include an `AnimationPlayer` somewhere under the root node and name your
clips per the table below. **Missing clips are silently ignored** — your
imported villager will still walk around the town, just without that clip.

| Clip name | Played when | Notes |
| --- | --- | --- |
| `idle` | standing still | loop |
| `walk` | moving across the town | loop, ideally synced to `WALK_SPEED ≈ 1.6 m/s` |
| `sleep_loop` | sleeping in bed | loop |
| `downed_loop` | knocked out (after a punch) | loop, lying on the ground |
| `recoil` | flinching from a verb (yell, threaten, stare, teabag) | one-shot, ~0.4s |
| `sit_idle` | on the couch | loop |
| `phone_idle` | scrolling phone on the couch | loop |
| `shower_idle` | in the shower | loop |
| `at_register` | working a cashier shift | loop |
| `at_desk` | working an office shift | loop |
| `pour` | working a barista shift | loop |

Echo uses your AnimationPlayer's first available match per state. If only `idle`
and `walk` are present, you get a basic walk-cycle character; the rest of the
states reuse `idle`. If none of the named clips exist, the model is shown
in T-pose.

### Authoring tips

- Use a single `Skeleton3D` and bind your mesh to it via a `SkinReference`
  before exporting — the GLTF exporter handles the rest.
- Keep clip lengths consistent so transitions don't pop. The runtime cross-fades
  ~0.15s between clips, no clip-name math required.
- The procedural body's `visual_root` rotates around `x` (lean forward when
  active), `z` (tilt during downed pose), and `y` (face direction). If your
  imported model has its own pose curves on those channels, they may layer
  visibly on top — keep idle pose neutral.

### Step-by-step: adding animations in Blender

For a model that already has a rig (Armature) bound to the mesh:

1. Open your `.blend` file. Select the Armature.
2. Switch the timeline editor at the bottom to the **Action Editor** (drop-down on the left of the editor strip, *Dope Sheet → Action Editor*).
3. Click **+ New** to create a new Action. Rename it to `idle` (exact name, lowercase, no spaces). Animate one full breath / sway loop on the armature bones.
4. Click the **shield icon** ("fake user") next to the Action name so Blender keeps it even if it isn't currently bound.
5. Click **+ New** again, name the next Action `walk`. Animate one full walk cycle (left foot forward → both planted → right foot forward → both planted is one cycle).
6. Repeat for each clip name in the table above. The minimum useful set is `idle` and `walk` — everything else falls back to `idle`.
7. Open the **NLA Editor** (Dope Sheet → NLA Editor). For each Action, click the small downward-pointing arrow next to its track name to **push it down** into the NLA. After this step, every Action you want exported should appear as its own NLA strip on the Armature.
8. **File → Export → glTF 2.0** (`.glb`). In the export dialog:
    - **Format**: `glTF Binary (.glb)`
    - **Include** panel: tick **Selected Objects** off, **Visible** on (or whatever picks up your full model).
    - **Animation** panel:
        - **Animation Mode**: `NLA Tracks`. (**Important** — this is the option that exports each NLA track as a separately-named clip.)
        - **Use Current Frame** off.
        - **Always Sample Animations** on.
        - **Optimize Animation Size** is fine to leave on.
9. Save the export as `villager_default.glb` (or `villager_<name>.glb`) directly into `EchoGame/models/`.
10. Open the project in Godot once so it imports the asset, then press F5. The console should print:
    ```
    [Echo/ModelLoader]   Greta anim clips: idle, walk, sleep_loop, ...
    ```
    listing every clip the loader could see. If that line says `(none)` or the names are wrong, jump back to step 7 — most often the NLA push-down was missed for one or more Actions.

### Step-by-step: using Mixamo animations

If you don't have a rigged model, the fastest path is Mixamo (free, Adobe-owned):

1. Visit `mixamo.com`, sign in, upload your character mesh as `.fbx`.
2. Mixamo auto-rigs it. Pick `Idle` from the animation library — download as `FBX Binary`, with **Skin** = "With Skin" (only for the first one), and "30fps".
3. Download additional animations one at a time: a walking animation, a sitting animation, a sleeping animation, etc. For these subsequent downloads use **Skin** = "Without Skin" so the FBX only carries the animation data.
4. Open Blender, import the rigged FBX. Drag-drop each animation FBX on top — Blender will import them as new Actions on the same Armature.
5. Rename Mixamo's verbose Action names (`mixamo.com|Walking`) to Echo's short names (`walk`).
6. Continue from step 7 of the Blender guide above (push to NLA, export glTF).

### Step-by-step: minimum-effort animations (no Blender)

If you just want **walking**, you can skip authoring entirely — drop in a Mixamo `.fbx` walk animation, but Echo can't load `.fbx` directly. You still need to export from a tool that produces `.glb`. Use Blender once as a passthrough (import FBX → export GLB).

### What if my clip names don't match?

The loader prints whatever clips it found on startup. Open the console after running the game, look for the `anim clips:` line for any villager, and if your clips are named `Walking` or `mixamo.com|Walk`, rename them in Blender's Action editor before re-exporting. The expected names are case-sensitive.

## Adding a new slot

`scripts/model_loader.gd` exposes `attach_simple(parent, slot)` for one-off
slots. Call it from wherever the placeholder is built; if it returns `true`,
skip the procedural geometry below it.
