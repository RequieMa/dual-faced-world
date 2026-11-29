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
| divergence + Jacobi pressure + projection | yes, 10 Jacobi iterations |
| MacCormack state correction | yes, one correction pass |
| vorticity confinement | yes, simplified |
| gas age / blue root | yes |
| 8-tap cubic B-spline volume sampling | yes |
| blackbody/soot LUT | yes |
| campfire logs/stones/embers/sparks | yes, primitive assets |

## Not achieved / not reference parity

| Reference feature | Our status |
| --- | --- |
| multigrid pressure V-cycle | no, only Jacobi |
| S2 gas products / smoke / CO | no independent field |
| full soot formation/oxidation | simplified |
| multiple curling flame sheets | still too vertical/parallel |
| SDF logs/coal bed/stones | primitive meshes only |
| light bounce from logs/stones | only an OmniLight |
| smoke scattering / heat haze / lens | no |
| reference camera/tonemap | different |
| integration into main stage | not done |

## Evidence

- v2 scene: `scenes/demo_fire_compute2.tscn`
- v1 scene: `scenes/demo_fire_compute.tscn`
- v2 screenshot (local): `%APPDATA%/Godot/app_userdata/二面世界 - Dual-Faced World/fire_compute_v2_sparks.png`
- current tests: `tests/run_all.gd` → 29 suites PASS

## Conclusion

The Godot compute/volume pipeline is real and working, but this is **not** a faithful
replication of the reference renderer yet. The remaining gap is mainly the
multigrid/S2/SDF/scene-lighting layer, not a shader parameter tweak.
