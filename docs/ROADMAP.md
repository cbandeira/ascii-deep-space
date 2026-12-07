# Roadmap

What is left to do in ASCII Deep Space. The scenes come one at a time; each one
is reviewed and approved before the next one starts.

## Done

- **Ringed World:** a banded gas giant with rings and moons, a nebula, stars,
  dust, meteors and comets.
- **Solar System:** a star with granulation and a corona, six planets on Kepler
  orbits with moons, an asteroid belt and a comet.
- **Nebula:** a 3D cloud of glowing gas and dark dust round five young stars,
  slowly changing shape.
- The idle launcher (GNOME on Wayland), the installer, the procedural soundtrack
  and the tray icon with its menu in English or Brazilian Portuguese.

## Next scenes

Each new scene is a `World` with its own layers. It reuses the engine (per-cell
ray casting into the depth buffer, glow, backdrop light) and the shared layers
where they fit: starfield, dust, meteors, the astronaut. The contract between
the parts is in [ENGINE.md](ENGINE.md). The art direction holds for all of them:
almost black background, violet / magenta / cyan / amber / gold, soft phosphor
glow, slow and calm motion, nothing that visibly repeats, and under 8 ms per
frame at the default character size.

### Black Hole

A black hole with an accretion disc, bending the light of the stars behind it.

- **Shadow and photon ring:** a disc of pure black (the shadow, about 2.6 times
  the horizon radius), edged by a thin, bright ring of light that went round the
  hole before reaching the eye.
- **Accretion disc:** a thin disc of hot gas, tilted a few degrees to the line
  of sight, turning on Kepler orbits (the inner edge much faster than the outer
  one), with turbulent streaks that shear as they turn. The colour runs from
  white-gold at the inner edge through amber to magenta and violet outside.
- **Doppler beaming:** the side of the disc coming towards the eye is brighter
  and bluer (towards cyan), the side going away dimmer and redder (towards
  amber).
- **Lensing:** each cell's ray is bent by the hole before it looks up the sky,
  so the stars and a faint nebula behind it are smeared into arcs near the
  shadow, with a second, mirrored image just outside the photon ring. The far
  side of the disc is seen above and below the shadow, bent over it. This needs
  the background as something a bent ray can look up (a sky texture by
  direction, or the starfield binned by direction) rather than plotted points.
- **Events:** now and then a hot spot orbits close to the inner edge and fades;
  rarely a clump of gas falls in along a spiral stream.
- **Camera:** goes round very slowly, a little above the disc's plane, so the
  bent image of the far side changes shape over minutes.

### Deep Space

A slow, contemplative journey forward through space.

- **Stars at a real distance:** unlike the fixed starfield of the other scenes,
  stars sit in a volume round the eye and drift past with parallax: near ones
  slide across quickly, far ones barely move. Stars that fall behind come back
  far ahead, unseen. No warp streaks: the speed stays calm.
- **Galaxies:** now and then a distant galaxy comes into view and grows very
  slowly: spirals with two or more arms of characters, a bright gold core,
  dust lanes, tilted at a random angle and turning imperceptibly. Some are
  ellipticals or edge-on discs.
- **Nebulae on the way:** faint patches of gas that the eye passes through,
  reusing the nebula field at low density.
- **Course:** the heading changes very gently over minutes, so the view never
  settles into one direction; now and then a lone star or a small planet passes
  close by.

### Binary Stars

Two stars going round their common centre of mass.

- **The pair:** a large gold or amber star and a smaller blue-white one, on
  eccentric Kepler orbits round the barycentre, a few minutes per orbit, both
  drawn like the solar system's star (granulation, limb darkening, corona).
- **Tides and mass transfer:** the large star is pulled into a teardrop towards
  its companion; a stream of gas leaves its tip and spirals into a small, bright
  accretion disc round the companion.
- **Light:** each star lights the side of the other that faces it; when one
  passes in front of the other, as seen from the eye, the eclipse dims the
  glow.
- **Around them:** a faint circumbinary dust ring, and optionally a planet far
  out on a slow orbit round both stars.
- **Camera:** close to the orbital plane, so the eclipses happen, drifting
  slowly above and below it.

## Other work

- **Debian package:** a `.deb` that installs the program, the idle launcher and
  the tray icon (postponed).
- **Scene changes during a long run:** today a scene is drawn once per start;
  the saver could cross-fade to another scene every so often.
- **Per-scene options in the tray menu:** the menu covers the global settings
  (idle time, scene, music, language); options such as the asteroid belt or the
  number of moons are only in `settings.json`.
- **Music:** one loop plays in every scene; each scene could have its own
  variation of the generated piece.
- **Automated checks:** a script that renders every scene at a few seeds and
  times, at several window sizes, and fails on a crash or on a frame over the
  time budget.

## Known issues

- **Solar System:** dust motes that pass in front of the star look like small
  holes in its disc.
- **Nebula:** it is the most expensive scene, about 5 ms per frame at the
  default character size. Smaller characters (`charSize` 0.5) mean about four
  times as many cells, which goes over the budget on slower machines.
- **Tray icon:** "Start service" waits for systemd, so the menu can freeze for
  a few seconds. If `idle.conf` has `IDLE_MINUTES=` twice, the menu changes the
  first line while the launcher reads the last one.
- **Multiple monitors:** the saver opens one fullscreen window; setups with
  more than one monitor are not tested.
