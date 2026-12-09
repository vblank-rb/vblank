# The licence of this folder

`dosbox-vblank-probe.patch` is a change to DOSBox (libretro's dosbox-svn core), so it is under
DOSBox's licence, the GNU General Public License version 2 or later. Its full text is `COPYING` in
the source.

The patch is the only DOSBox code in this repository. DOSBox itself is downloaded from where
it is published, and built on the machine that wants it. VBlank's gem carries the patch and not the core: the
gemspec lists `ruby-dos-emulator`'s source, and the core is downloaded when the gem is installed.

The licence does not reach the games built with VBlank. A DOS program holds none of DOSBox: the
emulator only plays it, to check it.
