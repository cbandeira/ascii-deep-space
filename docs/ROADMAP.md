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
- **Black Hole:** a black hole whose light bends the stars and the far side of
  its accretion disc round the shadow, with Doppler beaming, a photon ring, hot
  spots and gas falling in.
- **Deep Space:** a slow journey forward through space: near stars sliding past
  with parallax, distant galaxies (spirals, ellipticals, edge-on discs) growing
  very slowly, faint gas, a gently turning heading, and now and then a lone
  star or a small planet passing close by.
- **Binary Stars:** a gold giant pulled into a teardrop by its blue-white
  companion, a stream of gas falling from its tip into a small accretion disc
  with tidal arms and a hot spot, eccentric orbits seen near the orbital plane
  so the stars eclipse each other, a faint circumbinary dust ring and a planet
  going round both stars.
- A Debian package (`Linux/build-deb.sh`), published with each release and
  built on Ubuntu 24.04 (`Linux/build-release.sh`) so one package runs on 24.04
  through 26.10.
- 1.0.1: the command line works again on Ubuntu 26.04 and later (sdl2-compat),
  so the tray's Preview opens in a window.
- 1.1.0: an option to ask for the password when the saver ends, with a GNOME
  Shell extension that puts the prompt up at once; the idle launcher logs why it
  did not start the saver.
- 1.1.1: a change between battery and mains no longer counts as input, so it does
  not close the saver.
- 1.1.2: neither does an application that inhibits idling for a moment, which
  closed the saver or kept it from starting.
- 1.1.3: the idle launcher no longer opens a second saver over one opened by hand
  (**Show now**, or a keyboard shortcut).
- The idle launcher (GNOME on Wayland), the installer, the procedural soundtrack
  and the tray icon with its menu in English or Brazilian Portuguese.

## Adding a scene

Every scene planned so far is done. A new scene is a `World` with its own
layers. It reuses the engine (per-cell ray casting into the depth buffer, glow,
backdrop light) and the shared layers where they fit: starfield, dust, meteors,
the astronaut. The contract between the parts is in [ENGINE.md](ENGINE.md). The
art direction holds for all of them: almost black background, violet / magenta
/ cyan / amber / gold, soft phosphor glow, slow and calm motion, nothing that
visibly repeats, and under 8 ms per frame at the default character size.

## Other work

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

- **Black Hole:** the shooting stars, the dust and the astronaut are not bent
  by the lens; only the sky and the disc are.
- **Deep Space:** no shooting stars or dust in this scene: the shared layers
  are fixed in the world and would be left behind by the moving eye.
- **Binary Stars:** the teardrop shape of the giant only shows when the pair
  is seen from the side; seen along the line between the stars it looks round.
- **Solar System:** dust motes that pass in front of the star look like small
  holes in its disc.
- **Nebula:** it is the most expensive scene, about 5 ms per frame at the
  default character size. Smaller characters (`charSize` 0.5) mean about four
  times as many cells, which goes over the budget on slower machines.
- **Tray icon:** "Start service" waits for systemd, so the menu can freeze for
  a few seconds. If `idle.conf` has `IDLE_MINUTES=` twice, the menu changes the
  first line while the launcher reads the last one.
- **Password on exit:** the shell extension relies on GNOME Shell internals. It
  is tested on GNOME 51 only; where it fails, GNOME's own lock is used, which
  turns the monitor off for a moment before the prompt.
- **Multiple monitors:** the saver opens one fullscreen window; setups with
  more than one monitor are not tested.
