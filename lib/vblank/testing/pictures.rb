# frozen_string_literal: true

module VBlank
  module Testing
    # Does the cartridge draw what the game means? Run the same program on the interpreter and as a
    # cartridge in the emulator, and compare the whole screen, pixel for pixel.
    #
    #   class TitleTest < Minitest::Test
    #     include VBlank::Testing
    #     include VBlank::Testing::Pictures
    #
    #     def test_the_title_screen
    #       assert_backends_agree(Title.program, frames: 4)
    #     end
    #   end
    #
    # A test that checks a handful of pixels checks the ones whoever wrote it thought to look at.
    # That leaves the rest of the screen unwatched, so a lowering bug that draws in the wrong
    # place, or leaves something behind, or paints past an edge, can sit there green. This
    # compares every pixel of the console's screen, so the only way to pass is to draw the same
    # picture the interpreter does.
    #
    # The cartridge is the one for the console the program is built for: a Game Boy Color program
    # is played as a Color cartridge, a Super Nintendo program as a Super Nintendo one, and a
    # program that names no console as an Advance one.
    #
    # The interpreter is the answer key: it shows what the program MEANS. Any disagreement is a bug
    # in the cartridge the console's lowering built (or, now and then, in the interpreter's model
    # of the hardware — either way it is a real disagreement worth a look).
    #
    # It needs the emulator, the ruby-gba-emulator gem, which a game that only builds cartridges
    # does without; a game's Gemfile names it in its test group. Without it the check stops with
    # what to add to the Gemfile (see Diagnostics::Emulator). On a checked run (Testing.checked?)
    # the same lines ask whether the lowered game — as C, as JavaScript, as a Color cartridge —
    # draws what the interpreter draws.
    module Pictures
      SCREEN_W = 240
      SCREEN_H = 160
      PIXELS = SCREEN_W * SCREEN_H

      # How many frames the console spends getting to the game loop's first pass, before the
      # interpreter's frame 1 has an equivalent. The two backends both count frames, but they
      # don't start counting at the same moment: the console powers on, runs the cartridge's setup
      # and reaches the loop, while the interpreter starts at the first statement. So "the same
      # picture" means the console run is a couple of frames longer.
      #
      # These are measured, not derived — sweep both frame counts on an animated program and see
      # which pairing makes the frames identical. Two programs in each mode agree on the number,
      # and VBlank's test_console_line_up.rb re-measures it, so a change in boot cost shows up as
      # a failure there instead of as mysterious drift in every comparison.
      BOOT_FRAMES = {
        bitmap: 2, # same buffered (`tear_free: true`) or not
        tiled: 1,
        rotozoom: 1, # the other tile screen, and it boots the same
      }.freeze

      # How each console's picture lines up with the interpreter's: the frames it takes to reach its
      # first pass on each kind of screen (BOOT_FRAMES is the Advance's), and whether the picture
      # showing is always the pass before the last one it finished.
      #
      # A Game Boy Color cartridge's picture is a pass later: the Color's runtime copies a pass's
      # picture to the screen in the blank after the pass, whatever the screen, so what is showing is
      # the pass before the last one finished. A Super Nintendo cartridge and a Genesis cartridge do
      # the same. None has a turning screen here. The Genesis's painted screen needs seven frames to
      # show a program with no loop, measured; eight is kept.
      #
      # So a moving picture on any of them is lined up by its count of passes alone
      # (#console_picture_past_pass): the console plays until it has counted the pass after the one
      # asked for, however long it took to set up, and test_pictures_on_each_console_interpreter.rb,
      # test_pictures_on_the_super_nintendo_interpreter.rb and
      # test_pictures_on_the_genesis_interpreter.rb fail if one is compared at any other
      # frame. Their +boot_frames+ are only room enough to set up a program with no loop to count,
      # and the start of a run given +console_frames:+; more than enough is harmless there.
      LineUp = Data.define(:boot_frames, :shows_pass_before_last)
      LINE_UPS = Ractor.make_shareable({
                                         gba: LineUp.new(boot_frames: BOOT_FRAMES, shows_pass_before_last: false),
                                         gbc: LineUp.new(boot_frames: { bitmap: 9, tiled: 6 },
                                                         shows_pass_before_last: true),
                                         snes: LineUp.new(boot_frames: { bitmap: 8, tiled: 6 },
                                                          shows_pass_before_last: true),
                                         genesis: LineUp.new(boot_frames: { bitmap: 8, tiled: 6 },
                                                             shows_pass_before_last: true)
                                       })

      class OverBudget < StandardError; end

      # Run +program+ on both backends and assert they draw exactly the same screen.
      #
      # +frames+ is how many frames the interpreter plays; the console is run for the matching
      # number (see BOOT_FRAMES). For a program that halts or sits still the count barely matters;
      # for an animated one it selects which frame is compared. Give a list (`frames: [3, 5, 7]`,
      # or `frames: 1..20` for every frame of the first twenty) and each is compared, the first
      # that differs failing the test; each is a run of its own from power-on, so a long list is
      # slow. +keys+ are buttons held for the whole run, on both backends. +name+ is the
      # cartridge's title, which nothing compares.
      #
      # Without the emulator the test fails, saying what to add to the Gemfile, rather than
      # stopping with an error from inside the library.
      #
      # Every pixel is held to exactly the same color, display effects included. The emulator is
      # built for 32-bit color, so it widens each channel to eight bits and fades, tints and sees
      # through there, and the interpreter works each of those out the same way.
      #
      # On a native run there is no console to ask, and the question still has an answer worth
      # having there: does the game as C draw what the interpreter draws? So the same line plays the
      # program as C with the same buttons held and compares it with the interpreter on every frame,
      # every variable and the sound log with the picture (see CheckedPlayer, which is what comes
      # back). The frames the console would have needed mean nothing there. A JavaScript run asks
      # the same of the game as JavaScript.
      def assert_backends_agree(program, frames: 4, name: "DIFF", console_frames: nil, keys: [])
        each = frames.is_a?(Integer) ? [frames] : frames.to_a
        if console_frames && each.size > 1
          raise ArgumentError, "console_frames: gives the console's frame count for one frame. " \
                               "This check asks for #{each.size} frames. Give one frame, or leave out console_frames:."
        end
        if Testing.checked?
          # The checked player compares every frame and fails at the first that differs; that it
          # came back is the check passing, and minitest is told it was made.
          played = Testing.player_class.new.hold(*keys).run(program, frames: each.max)
          self.assertions += 1
          return played
        end

        each.each do |frame|
          oracle, console, ran = backend_pictures(program, frames: frame, name: name,
                                                           console_frames: console_frames, keys: keys)
          bad = mismatched_pixels(oracle, console)
          # Each frame compared is one assertion, so a test whose pictures agree reports them.
          self.assertions += 1
          next if bad.empty?

          flunk mismatch_message(bad, ran, console_frames || console_frames_for(program, frame), picture: oracle)
        end
      rescue OverBudget, LoadError => e
        flunk e.message
      end

      # A moving game whose passes take several frames, and not always the same number of them:
      # the frame a pass ends on is read between two pictures. So the console's frame +frame+ and
      # the ones after it, +tries+ in all, are read until one agrees with the interpreter played as
      # many passes as the console counted by then. Two passes in a row each a frame long, and
      # then a longer one, still leave one of three frames inside a pass.
      #
      # On the Advance's tear-free and tiled screens each frame is read with the passes counted a
      # frame earlier (#passes_beyond_counted_frame_before), as #assert_backends_agree reads it, so
      # every frame has an answer, the one a pass ends on too.
      def assert_backends_agree_by_passes(program, frame:, keys: [], name: "DIFF", tries: 3)
        return assert_backends_agree(program, frames: frame, keys: keys, name: name) if Testing.checked?

        differing = (frame...(frame + tries)).map do |read|
          oracle, console, = backend_pictures(program, frames: read, console_frames: read, keys: keys, name: name)
          mismatched_pixels(oracle, console).length
        end
        assert_includes differing, 0, "none of frames #{frame} to #{frame + tries - 1} agreed, holding #{keys.inspect}"
      end

      # Both backends' screens for the same program, as arrays of 15-bit colors a row at a time
      # (read one with `pixel_at`), and how many frames the interpreter played to match. Use this directly to
      # assert on a known disagreement — a bug that's filed but not fixed — instead of failing
      # the build.
      # @return [Array(Array<Integer>, Array<Integer>, Integer)] the interpreter's, the
      #   console's, the interpreter's frame count
      #
      # On a native run the second picture is the game as C's, after the same frames with the same
      # buttons held, so every test written as "the two pictures agree" asks it of the lowering the
      # run is for. The C is checked against the interpreter on every frame on the way there
      # (CheckedPlayer), and the frames the console would have needed mean nothing. On a JavaScript
      # run it is the game as JavaScript's, the same way.
      def backend_pictures(program, frames: 4, name: "DIFF", console_frames: nil, keys: [])
        return lowered_pictures(program, frames, keys) if Testing.checked?

        played = console_frames || console_frames_for(program, frames)
        beyond = passes_beyond_counted_frame_before(program)
        if console_frames.nil? && line_up(program).shows_pass_before_last
          console, passes, played = console_picture_past_pass(program, frames, name, keys)
        elsif waits_inside_passes?(program)
          console, = console_picture(program, played, name, keys)
          passes = nil
        elsif beyond
          console, passes, counted = console_picture_with_earlier_count(program, played, name, keys)
        else
          console, passes = console_picture(program, played, name, keys)
        end
        ran = if counted&.positive? then counted + beyond
              elsif passes then oracle_frames_for(program, frames, passes, played)
              else frames
              end
        # What the interpreter shows, not what it stored. A fade, a tint and the camera all
        # change the picture without touching a drawn pixel, so reading the stored cells
        # would compare a picture nobody is looking at against one the console really put out.
        oracle = advance_oracle(program).hold(*keys).run(program, frames: ran).screen.shown
        [oracle, console, ran]
      end

      # Every pixel the two pictures disagree on, as [x, y, interpreter_color, console_color].
      # A picture is as wide as the screen of the console it was drawn for, the one whose
      # screen has as many pixels as it does.
      def mismatched_pixels(oracle, console)
        width = picture_width(oracle)
        (0...[oracle.length, console.length].max).filter_map do |i|
          next if oracle[i] == console[i]

          [i % width, i / width, oracle[i], console[i]]
        end
      end

      # The colour at (x, y) of a picture `backend_pictures` handed back, whichever console's
      # screen it was drawn on.
      def pixel_at(picture, x, y)
        picture[(y * picture_width(picture)) + x]
      end

      # How many pixels across a picture is: as wide as the screen of the console whose screen
      # has as many pixels as it does.
      def picture_width(picture)
        found = Console::DESCRIPTIONS.values.find { |d| d.screen_width * d.screen_height == picture.length }
        found ? found.screen_width : SCREEN_W
      end

      private

      # The interpreter as the console's cartridge is held to it: fogging a place's faces as the
      # Advance does, where +program+ is one of its own (GBA::FaceFogShades).
      def advance_oracle(program)
        interpreter = IR::Backends::Reference.new
        return interpreter unless program.described_console.fogs_with_listed_colors

        IR::Backends::GBA::FaceFogShades.tell(interpreter, program)
      end

      # The Advance shows a finished pass from the frame after it ends. The game finishes a pass
      # part-way down a frame, and that is when the pass is counted. What it drew is shown from the
      # next frame: the page it painted, on the tear-free bitmap screen, swapped in as that frame
      # starts; the scroll and the sprites, on a tiled screen, written in the blank before it. So the
      # picture read at the end of a frame is the passes counted by the end of the frame before.
      # On the frame a pass ends on, the count is a pass ahead of the picture; a game that keeps up
      # ends a pass on every frame, so it is a pass ahead on every one of them.
      #
      # This is how many passes past that count the interpreter plays to show the same picture, or
      # nil for a program this line-up is not for. None on the tear-free screen. One on a tiled
      # screen, since the interpreter shows the scroll and the sprites a pass late as well (the
      # framework's drawing lag; see "Which frame's numbers the picture was drawn from" in
      # .claude/rules/testing.md).
      #
      # Both were measured on a game whose pass takes several frames, with the count of pixels that
      # differ from the interpreter's picture after each pass: on every frame, one pass, and only one,
      # differs by none. Read by the passes counted on the frame itself, the tear-free screen was a
      # pass behind on the frame a pass ends, and the tiled one on every frame inside a pass.
      #
      # The turning screen was not measured, so it stays on #oracle_frames_for, and so does a
      # single-buffered bitmap screen, which the game paints while it is shown.
      def passes_beyond_counted_frame_before(program)
        return nil if line_up(program).shows_pass_before_last

        screens = program.walk.select { |node| node.kind == :screen }
        return nil if screens.empty?
        return 0 if screens.all? { |screen| screen.mode == :bitmap && screen.buffered }

        1 if screens.all? { |screen| screen.mode == :tiled }
      end

      # Does the game wait for the screen itself, inside its loop (a `wait_vblank` in a `repeat`,
      # an `if` or a routine), so that a pass takes several frames on the interpreter as well as on
      # the console? The interpreter's frames then are the console's, one for one, and not the
      # passes the console counted. A game whose pass was four waits was measured on the Advance:
      # on every frame from the first to the fourteenth no pixel differed when the interpreter's
      # frame +n+ was paired with the console's +n+ plus its set-up frames, and the pairing by
      # passes did not agree. Only a program with a game loop is asked, since only it counts
      # passes. The loop's own wait stands straight in the loop, and one before the loop straight
      # in the program, so a wait anywhere else is the game's.
      def waits_inside_passes?(program)
        nodes = program.walk.to_a
        nodes.any? { |node| node.kind == :loop } &&
          nodes.any? { |node| node.kind == :wait_vblank && !%i[loop program].include?(node.parent&.kind) }
      end

      # The console's picture after +console_frames+ frames, the passes it had counted by then, and
      # those it had counted a frame earlier (#passes_beyond_counted_frame_before). One run, read a
      # frame short of the end and then played on a frame. The counts are nil for a program with no
      # loop to count.
      #
      # Before the first pass ends the count a frame earlier is none, whether the game was in its
      # first pass then or still setting up, and only the second has nothing of a pass to show; so
      # #backend_pictures lines that frame up as before, on the count at its end.
      def console_picture_with_earlier_count(program, console_frames, name, keys)
        Diagnostics::Emulator.load!
        rom = console_kit(program).builder.cartridge_for(program, title: name)
        reader = Diagnostics::Verifier.new(rom, frames: [console_frames - 1, 0].max, keys: IR::Buttons.mask(keys),
                                                count_passes: true)
        counted = reader.passes
        reader.step(1)
        [game_screen_of(program, reader.frame_gba), reader.passes, counted]
      end

      # The failure for +bad+ differences (PictureMismatch says it), on the screen of +picture+, the
      # interpreter's.
      def mismatch_message(bad, frames, console_frames, picture:)
        width = picture_width(picture)
        PictureMismatch.new(differences: bad, frames: frames, console_frames: console_frames, width: width,
                            height: picture.length / width).message
      end

      # The console's picture after +console_frames+ frames, and how many passes of the game loop it
      # managed in them — nil for a program with no loop to count.
      #
      # A frame means two different things once a game is over budget. The interpreter runs the
      # game loop once per frame it is asked for, whatever the body costs. The console runs it
      # once per frame it has time for. So a game whose pass takes two display frames plays half
      # as much game per frame on the console, and the boot offset stops being the whole story:
      # measured on a first-person view, holding a button for 40 frames walked the player nearly
      # twice as far in the interpreter as on the console.
      #
      # So the two are lined up on passes of the loop, not on frames. The console is run for its
      # frames while the emulator counts how many times the game loop was entered, and the
      # interpreter is then run for exactly that many passes. No ratio, no measurement, no cost
      # model, and it stays right when the game gets faster or slower. For a game that fits, the
      # count agrees with the boot offset and nothing changes.
      #
      # The same count answers a second question, which is where it earns its keep. BOOT_FRAMES
      # is one number per screen mode, measured on a program with almost nothing to set up. A
      # real game has a map to upload and a cast to declare, reaches its loop a frame later, and
      # is then one pass behind for the whole run however fast the game itself is. To the picture
      # that is the same thing as being slow — a pass fewer to show — and the pass count already
      # shows it, whichever of the two it was.
      #
      # A game whose picture cannot be caught half-drawn can be lined up this way (see
      # #shows_finished_passes?). A single-buffered bitmap game caught mid-pass has a half-drawn
      # picture that no interpreter frame can match — so that one is refused, with the reason,
      # rather than compared at two different moments and the lowering blamed.
      #
      # The console runs the same bytes the interpreter is given. Counting passes by adding a
      # variable and an instruction to the game loop would mean the cartridge every pixel was
      # proved identical about was not the cartridge that ships — and one extra instruction can
      # tip a routine out of the console's quick memory, which changes the timing and therefore
      # changes what is being compared. So nothing is added to the program: on an Advance the
      # emulator counts arrivals at the loop's own instructions, and a Color's runtime keeps a
      # count of its waits for the screen that the reader reads (Verifier#passes).
      #
      # The cartridge is the program's console's, built by the part its kit names
      # (Console::Kit#builder) and read back by the one reader: a program built for the Game Boy
      # Color is played as a Color cartridge, and one that names no console as an Advance cartridge.
      #
      # A comparison with the console is a check of the cartridge, so a checked run never asks for
      # one: #backend_pictures hands it the lowered game's picture instead.
      def console_picture(program, console_frames, name, keys)
        Diagnostics::Emulator.load!
        rom = console_kit(program).builder.cartridge_for(program, title: name)
        reader = Diagnostics::Verifier.new(rom, frames: console_frames, keys: IR::Buttons.mask(keys), count_passes: true)
        [game_screen_of(program, reader.frame_gba), reader.passes]
      end

      # A console whose picture is the pass before its last (LineUp#shows_pass_before_last), played
      # a frame at a time until it has counted the pass after +frames+, so its picture is pass
      # +frames+ however long its cartridge took to set up. Its picture, the passes it counted and
      # the frames it played. A program with no loop to count plays the console's set-up frames
      # past +frames+ (LineUp#boot_frames), as #console_picture does.
      #
      # A console's set-up is not a number to write down here: it moves whenever its runtime's start
      # gets quicker or slower (a game with more to clear or copy takes longer too), and a fixed
      # count of frames then compares a later pass than the one asked for. The count of passes says
      # where the game is, so the console plays until the count says it is there.
      def console_picture_past_pass(program, frames, name, keys)
        Diagnostics::Emulator.load!
        rom = console_kit(program).builder.cartridge_for(program, title: name)
        played = [frames, 1].max
        reader = Diagnostics::Verifier.new(rom, frames: played, keys: IR::Buttons.mask(keys), count_passes: true)
        if reader.passes.nil?
          set_up = console_frames_for(program, frames) - played
          reader.step(set_up)
          return [game_screen_of(program, reader.frame_gba), nil, played + set_up]
        end
        counted = reader.passes
        waiting = 0 # frames since the console last counted a pass
        while reader.passes <= frames && waiting < MOST_FRAMES_FOR_A_PASS
          reader.step(1)
          played += 1
          waiting = reader.passes == counted ? waiting + 1 : 0
          counted = reader.passes
        end
        refuse_too_slow_to_finish_pass!(reader.passes, frames, played)
        [game_screen_of(program, reader.frame_gba), reader.passes, played]
      end

      # How many frames #console_picture_past_pass waits for the console to count its next pass before it
      # stops waiting: five seconds of a console's set-up, or of one slow pass. It is a wait for each pass,
      # so a game with slow passes that keeps going is waited for however many passes are asked.
      MOST_FRAMES_FOR_A_PASS = 300

      # A game still short of the pass after the wait fails. Compared at the pass it did reach, its picture
      # would agree with the interpreter's at that pass whatever its speed, so a cartridge that takes more
      # than MOST_FRAMES_FOR_A_PASS frames for a pass would be checked as if it kept up.
      def refuse_too_slow_to_finish_pass!(passes, frames, played)
        return unless passes && passes <= frames

        raise OverBudget,
              "The console had counted #{passes} passes after #{played} frames, and the check waits for #{frames + 1}. " \
              "A pass that takes more than #{MOST_FRAMES_FOR_A_PASS} frames is too slow to compare. Make the game " \
              "do less in a pass, or ask for fewer passes."
      end

      # The part of the console's +picture+ that is the game's own screen. A game shown in a border
      # (Console::Description#bordered?, a Game Boy Color's screen on the Advance) is played by the
      # interpreter on a screen of its own size, so the cartridge's is compared in the middle, where
      # the game's screen is; the border is the cartridge's own, checked by tests of its own. Any
      # other game's screen is the whole picture.
      #
      # A game of big pixels (Console::Description#bigger_pixels?) is played by the interpreter on
      # its small screen, so the cartridge's picture is read a pixel of the game's at a time: the
      # top left of each square the console shows it as. That the other three of the square match it
      # is the lowering's own test's to check (test/lowering/gba/).
      def game_screen_of(program, picture)
        console = program.described_console
        return pixel_squares_of(console, picture) if console.bigger_pixels?
        return picture unless console.bordered?

        left, top = console.border_corner
        across = console.whole_screen_size[0]
        (0...console.screen_height).flat_map { |y| picture[((top + y) * across) + left, console.screen_width] }
      end

      # The top left pixel of each square +console+ shows one of the game's pixels as, in rows.
      def pixel_squares_of(console, picture)
        size = console.pixel_size
        across = console.shown_screen_size[0]
        (0...console.screen_height).flat_map do |y|
          (0...console.screen_width).map { |x| picture[(y * size * across) + (x * size)] }
        end
      end

      # The interpreter's picture and the game as C's (or as JavaScript's) after +frames+ frames,
      # with +keys+ held.
      # The interpreter plays the program as the lowered game's player does: on the Game Boy
      # Color's run, as a Color program, on its screen.
      def lowered_pictures(program, frames, keys)
        native = Testing.player_class.new.hold(*keys).run(program, frames: frames).screen.shown
        player = Testing.player_class
        played = player.respond_to?(:program_played) ? player.program_played(program) : program
        # A build checked this way is no Advance cartridge, even played as the Advance, so the
        # interpreter paints its own picture.
        oracle = IR::Backends::Reference.new.hold(*keys).run(played, frames: frames).screen.shown
        [oracle, native, frames]
      end

      # A game whose picture cannot be lined up on passes is allowed to be this many passes
      # short of the frame count. The boot offset was measured on a program with almost nothing
      # to set up; one with tiles to upload or hot code to copy reaches its loop a frame later,
      # and a still picture cannot show it. A game over budget by a whole frame a pass falls
      # further behind than this within a few frames, so a test that wants the strict check
      # runs more of them.
      BOOT_SLACK = 1

      # How many frames the interpreter plays so its picture is the one the console showed.
      #
      # The two are lined up on passes (see #console_picture), and a boot offset that puts the
      # console a pass behind is the same thing as a slow game: whether the console spent a frame
      # uploading tiles or a frame drawing, it has one pass fewer to show. So a program whose
      # picture is a finished pass is compared at the passes it finished, and the boot offset is
      # only there to give it enough frames to make them. This is what BOOT_SLACK cannot do: it
      # forgives a missing pass, which is right for a still picture and a frame of drift for a
      # moving one.
      #
      # A console that boots inside the offset has finished at least as many passes as were
      # asked for, and then the number asked for is the one to play — the surplus is slack in
      # the offset rather than a moment the caller wanted.
      #
      # A single-buffered console past the frame count is compared at the passes it finished. Run
      # for the bitmap boot offset, every single-buffered program tried finished a pass more than
      # was asked for — the offset gives that screen a frame of room to spare — and on a screen the
      # game paints straight into, the picture is the last pass painted, since a game that keeps
      # up stops in the wait between two passes. Played at the frame count instead, the
      # interpreter shows the pass before, and anything that changes every pass — a pose, a
      # position — reads as a frame of drift that is not in either backend. A screen that shows
      # finished passes (tear-free, tiled) shows the one before the last painted, and is left to
      # the frame count as it always was. Below the frame count a single-buffered program keeps
      # BOOT_SLACK's tolerance on purpose: a pass short there is either a late boot or a game over
      # budget caught mid-pass, and the count cannot tell the two apart.
      #
      # A console whose picture is always the pass before its last (LineUp#shows_pass_before_last)
      # is compared at that pass, however many it made: its picture is never half-drawn, and is
      # never the last pass's either.
      #
      # On the Advance, a tear-free or tiled program comes here only for a frame before its first
      # pass ended; from then on #passes_beyond_counted_frame_before lines it up.
      def oracle_frames_for(program, frames, passes, console_frames)
        return [passes - 1, 0].max if line_up(program).shows_pass_before_last
        return passes if passes > frames && !shows_finished_passes?(program)
        return passes if passes < frames && shows_finished_passes?(program)
        return frames if passes >= frames - BOOT_SLACK

        raise OverBudget,
              "The console went round the game loop #{passes} times in #{console_frames} frames. A game that " \
              "keeps up goes round at least #{frames - BOOT_SLACK} times. So this game is too slow for its " \
              "frame. Its screen keeps one picture, and the console was stopped in the middle of drawing it. " \
              "No frame of the interpreter matches a half-drawn picture. To compare it, use " \
              "screen :bitmap, tear_free: true, or compare a picture that does not change."
      end

      # Is the picture this program shows the state of a pass the console finished, rather than
      # one it is in the middle of?
      #
      # A tiled screen has no framebuffer the game paints into. The game moves variables, and
      # the framework writes the sprite table and the scroll registers in one go right after
      # the vblank, so whatever the display is composing, it is composing from one pass's
      # numbers. A tear-free bitmap screen reaches the same place by the other road: it keeps
      # two pictures and shows the one that is finished. Only a single-buffered bitmap screen
      # can be caught half-drawn — the game paints straight into the picture the display is
      # reading — and that is the one this is false for.
      def shows_finished_passes?(program)
        screens = program.walk.select { |node| node.kind == :screen }
        screens.any? && screens.all? do |screen|
          screen.mode == :bitmap ? screen.buffered : %i[tiled rotozoom].include?(screen.mode)
        end
      end

      # How many frames to run the console so its picture lines up with the interpreter's after
      # +frames+. A program that switches display mode mid-run (a bitmap title handing off to a
      # tiled game) has no single answer, so it has to name which it wants.
      def console_frames_for(program, frames)
        modes = program.walk.select { |n| n.kind == :screen }.map { |n| n.mode }.uniq
        if modes.length > 1
          raise ArgumentError,
                "This program uses more than one kind of screen (#{modes.inspect}). Each kind takes a " \
                "different number of frames to start, so the check cannot work out how long to run the " \
                "console. Give the console's frame count with console_frames:."
        end
        frames + line_up(program).boot_frames.fetch(modes.first || :bitmap)
      end

      # How the picture of +program+'s console lines up with the interpreter's (LINE_UPS).
      def line_up(program) = LINE_UPS.fetch(console_kit(program).name)

      # The kit of the console +program+ is built for: the Advance's for one that names none.
      def console_kit(program) = Console.for(program.described_console.name)
    end
  end
end
