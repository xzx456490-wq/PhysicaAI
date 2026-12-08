# Black-hole disk: brightness, not capture

The light-path lookup and projected silhouette are unchanged. The shader now
computes a per-ray energy shift for orbiting gas at each emitting intersection.
For a Schwarzschild black hole, circular gas outside the innermost stable
orbit, and a static observer at infinity, set G=c=M=1. Then
`g = sqrt(1-3/r) / (1 - lambda / r^(3/2))`, where lambda is the photon's
signed axial angular momentum per unit energy. Multiplying a model emitter's
frequency-integrated radiance by **g^4** brightens the approaching side and
dims the receding side. Viewed straight down the disk axis the longitudinal
term vanishes, but gravitational/transverse redshift remains. Lengths from
the existing lens lookup are in apparent critical-impact radii
(3 sqrt(3) M), *not* horizon radii (2 M). None of this changes the integrator.
See [Luminet 1979, A&A 75, pp. 232–233, eqs. 18–20](https://articles.adsabs.harvard.edu/pdf/1979A%26A....75..228L).

The emitting gas, opacity, colour palette and lens response remain illustrative.
The existing close-camera foreground slab and stratified disk are not a full
relativistic camera or fluid model; motion, self-gravity, Kerr spin and
frequency-resolved plasma radiation are not computed by this shader. All
three illustrative layers use the equatorial circular-flow transfer. Directions
outside the physically attainable range (at a proxy edge) are clamped to the
local circular speed.

Reproduce the optical calculation in a native Godot 4.5.2 Forward+ session:
`godot --path . --script res://tests/black_hole_transfer_test.gd`.
This dispatches the **shipping shader function** on an actual rendering
device and checks five closed-form limits. For camera A/B comparisons use
`tests/black_hole_optics_visual.gd` on each build with the same camera, clock
and viewport. Compare an inclined view and the nearly face-on view, not just
one dramatic angle. For physical capture vs grazing, use
`tests/black_hole_capture_test.gd` separately.


The saved/editor draw radius is an artistic request, not an event horizon or a world-wide scale rule.
The renderer limits the illustrated shadow/flow above the normal portrait size (a true large horizon is never capped).
Only a local margin around the solver's actual horizon, tide scale and material surface can switch another body into
stable physical display units. Outside this physical neighborhood, changing only the black hole's mass cannot reset
untouched planets' mesh radii. The capture and tidal predicates themselves do not include this margin.

An older save can already contain exact-scale flags persisted by the earlier, over-wide rule. The old format cannot
distinguish intentionally positioned/separated bodies from the bad flags; loading does not silently erase them.
Undoing to before that edit in the original session, opening an earlier save, or starting a fresh solar system
restores the unmodified starting scale policy.
