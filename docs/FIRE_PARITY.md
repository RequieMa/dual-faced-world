# Fire parity status

Reference: `external-assets/_work/procedural-fire-reference/`  
Our demo: `scenes/demo_fire_compute2.tscn`

## Achieved in Godot

| Feature | Status |
| --- | --- |
| GPU compute instead of billboard/CPU | yes |
| Shared main/local `Texture3D` | yes |
| 64³ temperature/soot/fuel state | yes |
| velocity field + semi-Lagrangian advection | yes |
| MacCormack state correction | yes, one correction pass |
| vorticity confinement | yes, simplified |
| 3-level pressure V-cycle | yes, 64→32→16 with prolong/smoothing |
| S2 smoke / CO / gas age field | yes |
| gas age / blue root | yes |
| 8-tap cubic B-spline volume sampling | yes |
| blackbody/soot LUT | yes |
| ACES tonemap / dark scene | yes |
| logs, stones, embers, sparks, smoke particles | yes, primitive assets |
| reusable asset test gate | yes, `tests/test_fire_compute_assets.gd` |

## Not achieved / not reference parity

| Reference feature | Our status |
| --- | --- |
| full multigrid V-cycle with residual/restrict recursion | no, fixed 3-level pass |
| full soot formation/oxidation model | simplified |
| multiple wide curling flame sheets | still too vertical/narrow |
| SDF logs/coal bed/stones | primitive meshes only |
| light bounce from logs/stones | only an OmniLight |
| smoke scattering / heat haze / lens | no |
| reference camera/tonemap/framing | close but not identical |
| integration into main stage | not done |

## Evidence

- v2 scene: `scenes/demo_fire_compute2.tscn`
- v1 scene: `scenes/demo_fire_compute.tscn`
- v2 screenshot (local): `%APPDATA%/Godot/app_userdata/二面世界 - Dual-Faced World/fire_smoke2.png`
- current tests: `tests/run_all.gd` → 30 suites PASS

## Conclusion

The Godot compute/volume pipeline is real and working, and now includes
velocity/pressure/MacCormack/vorticity/S2/ACES. It is still **not** a faithful
replication of the reference renderer: the remaining gap is the full multigrid
solver, the SDF scene/light bounce, and the wide curling flame sheets.

Do not claim parity or integrate this into the main stage until a screenshot
comparison against the reference has been accepted by the project owner.

## Round 36 final status

At the end of the current goal rounds this remains a **prototype**, not a
faithful replication:

- the standalone demo is stable and inspectable at `scenes/demo_fire_compute2.tscn`;
- the full multigrid/SDF/scene-lighting parity work is still outstanding;
- main-stage integration is intentionally not attempted without visual acceptance;
- the last verified test run is 30 suites PASS.

The next concrete step is not another parameter tweak: it is a side-by-side
screenshot/parity gate against the reference, followed by the remaining
multigrid and SDF scene work if the comparison is accepted.
