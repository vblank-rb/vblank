# frozen_string_literal: true

require VBlank.root.join("lib/vblank/ir/backends/routine_names").to_s # FRAME_ROUTINE and IRQ_ROUTINE, re-exported below

module VBlank
  module Cartridge
    # What the build worked out about a cartridge: everything a finished ROM needs to report
    # on itself, and nothing it needs to run.
    #
    # A cartridge is finished the moment its header, checksum and padding are written, and it
    # boots on the console knowing none of this. But a great deal was settled on the way there
    # that nobody can recover afterwards by reading the bytes back — which routines were kept
    # in the console's quick memory, where each variable landed, which loops held their counter
    # in a register — and where every routine ended up. So `rom.profile` cannot report on a
    # cartridge without it, and the build is the only thing that knows.
    #
    # It arrives in one piece, which is most of why it exists. These were six fields a caller
    # set on a ROM one at a time after assembling it, so between the assemble and the sixth
    # line there was a ROM that was a valid cartridge and half a report — and nothing showed
    # which of the two you were holding. Now a ROM either has a record or has none, and having
    # none is exactly what "assembled straight from machine code" means.
    # +build_options+ is what the build was told rather than what it worked out — the cartridge
    # timing it asks for at boot, and whether it chose what to keep in quick memory — and it is
    # here because measuring a cartridge means building it again, the same way: a ROM measured
    # with different settings is not the ROM that ships, and the difference between code in the
    # cartridge and code in the console's quick memory is a factor of about two and a half.
    #
    # +findings+ is what the guardrails said about the program, kept so a report asked for as
    # data can carry them beside the numbers. Empty until the build's own checks have run — the
    # backend makes the record before those checks exist, since they price with it.
    #
    # +emitted+ is what each node of the program turned into — how many instructions, and how
    # many of them jump. Most of the estimate's weights are a whole number of instructions at
    # one instruction's price, which is a fact the lowering has exactly and a measurement can
    # only recover, so the lowering records it here rather than both recording it separately. See
    # IR::Backends::GBA::Attribution.
    # +routines+ is the span of addresses each routine really occupies while the console runs
    # it, which is what lets a profile of the finished cartridge be reported in the author's own
    # names. It cannot be recovered from the bytes: a routine kept in the console's quick memory
    # was copied there at boot and runs nowhere near where it sits in the cartridge. The setting
    # up before the game loop is in it too, though it is no routine, and so is each loop in that
    # setting up that fills a list — inside the setting up's own span, which is the one place two
    # spans here overlap (see IR::Backends::GBA#setting_up_addresses).
    # +video_memory+ is how much of the console's picture memory the sprites and background
    # tiles took, and how much the framework's own choice of storage saved. Nothing in a running
    # cartridge can show the second half: the pictures are there at the size the build chose them,
    # and what they would have cost the other way is gone.
    # +timer_handlers+ is where each timer's on_tick body starts and the rate its program asked
    # for. A handler is emitted inline inside the one routine the console interrupts into, so it
    # has no name of its own in +routines+ — but its first instruction runs exactly once per tick
    # answered, which is what lets a profile count the ticks that really arrived.
    # +voices+ is where the console keeps the sounds it is playing and where each sample landed
    # in the cartridge (see IR::Backends::GBA::Mixer::VoiceTable), or nil for a program that
    # plays no samples. It is what lets a finished cartridge be asked what it is playing.
    # +sound_drops+ is where it counts the sounds it could not play, for the same reason and with
    # the same catch: they are hidden variables, so only the build knows their addresses (see
    # IR::Backends::GBA::Mixer::DropTable). nil where nothing plays and nothing can be lost.
    # +video_copies+ is every copy into video memory the game makes while it runs — tiles it
    # paints, a map handed to a background, a sprite's next frame — each with where the
    # instruction that starts it runs from and how many bytes it moves. That instruction runs
    # once per copy, so a profile counts the copies without anything added to the cartridge.
    # +late_pages+ is where the instructions run from that show a page at once although it was
    # finished too late for its break (see IR::LatePages), so a profile counts those pages the
    # same way — each saying whether it shows the page part way down the picture, where it can
    # tear, or in the break, where it cannot. Empty for a game whose screens all wait.
    # +gap_ends+ is where the instruction runs from that ends the gap after a game loop's wait (see
    # IR::Frames.gap_ends), where the screen's updates for the break the wait woke in are done. A
    # profile reads the line the screen is on as each pass reaches it, so a gap that ran past the
    # next break is named, though nothing is added to the cartridge. Empty for a game with no loop
    # that waits.
    # +sprite_slots+ is which of the console's 128 places each declared sprite was given — one
    # each for most, several in a row for a picture too big to draw in one go. The console's own
    # table shows which place a sprite is in and nothing more, so without this nothing can get
    # from a place back to the name the game wrote. Empty for a game with no sprites.
    # +sprite_offsets+ is how far along the build moved each of a sprite's stored poses, and it
    # is what keeps +sprite_slots+ honest about where. A pose is stored trimmed to the part of
    # the canvas it actually draws on, and the sprite is then told to stand that much further
    # along so the picture lands where the author put it — and a pose drawn backwards is trimmed
    # from the other side, so it stands a different amount further along. Both are the build's
    # own doing and neither is anything the game wrote, so a place read back off the console has
    # to have them taken off again before it means the corner of the picture. Keyed by the place
    # in that table, then by the two things a row of it holds about which pose it is holding: its
    # first tile, and whether it is being drawn backwards.
    # +sprite_pictures+ is which picture each sprite is showing, by the name the game gave it,
    # keyed as +sprite_offsets+ is: by a sprite's first place, then by what tells its poses
    # apart there. A picture cut into pieces is named on its first place alone. It is what lets a
    # running cartridge be asked which picture a sprite shows, as the interpreter names it.
    # +sprite_pose_choices+ is where those two cannot give one answer, keyed as they are: two
    # poses trimmed to the same stored tiles at different places on their canvas hold the same
    # row, moved by different distances, so the row cannot say which it is. Each such place is a
    # PoseChoices: the poses each such key could be, a PoseChoice each, and where the game keeps
    # the pose it picked, which is what tells them apart. Neither of the other two leaves the key out.
    # +streamed_sprite_pose_vars+ is the exception to that keying, and it exists because a sprite with
    # more pictures than sprite memory holds keeps one of them there at a time — so every pose of
    # it goes into the same place, and the place stops telling the poses apart. Such a sprite's
    # +sprite_offsets+ are counted by pose number instead, and this gives where to read the pose
    # number from: the address of the variable the cartridge writes as it copies a frame in. A
    # place in here is what marks which of the two keyings that place's offsets use. Empty for a
    # game whose sprites all keep every picture they can show.
    # +lists+ is where each list landed — its first slot, its capacity, its width, and where its
    # length is kept (see IR::Backends::GBA::Lists#list_places). It is what lets the build measure
    # its game with every collection held full, which is a state a game reaches only in play.
    # +sprite_runs+ are the runs of that table drawn in an order the game works out (see
    # Builder#draw_in_order), and they are where +sprite_slots+ stops being the whole answer:
    # in such a run a sprite's rows move every frame, to whichever place its turn in the order
    # puts it. Each gives where the cartridge keeps the order — a byte per sprite, back to front —
    # and each sprite's own place and how many places it takes, so a place read off the console
    # can be taken back to the sprite in it. Empty for a game that orders nothing.
    # +sprite_turns+ is the other place +sprite_slots+ stops being the whole answer: sprites of
    # scenes never up together take turns at the same places (see IR::SpriteRows), so a place
    # can be any of several sprites. Keyed by the place, each turn names whose it is and its
    # +sprite_offsets+, and where the cartridge keeps the value the variable picking the scenes
    # held when the table was last written for a change of scene — the turn whose value that is
    # is the one in the place. Empty for a game whose places are each one sprite's.
    # +held_sprites+ is the third: a game with more rows than the console's table holds keeps
    # them in a bigger copy, and copies the ones showing into the console's table each frame (see
    # IR::Backends::GBA::SpriteDrawing::HeldTable), so a row of the console's is whichever of the
    # copy's came to it. It gives where the cartridge notes, a half a row, which of the copy's
    # rows each holds, and where it counts the rows left out of a full table. nil for a game
    # whose rows fit.
    # +data_assets+ is each piece of data the build laid down in the cartridge after the code, by
    # name (DataAsset): where it starts in the file, how many bytes it takes there, how it is packed
    # (:lz77, :rle, or :none) and how many bytes it is unpacked. It is what a port of the cartridge
    # reads its facts from, since the bytes alone do not show where one asset stops and the next starts.
    # +colors_short+ is where the console counts each time a sprite drawn with a list of
    # colours that borrows a group found none free, and was drawn in another list's colours
    # (see IR::Backends::GBA::ScreenLayout::LentColors) — hidden variables, like the dropped
    # sounds' count — and whose those lists are (ColorsShort). nil for a game whose lists all
    # have a group of their own.
    # +routine_statements+ is, for every routine, the line of the game that wrote each of its
    # statements and the bytes that statement's code takes, counted from the routine's first
    # instruction (see IR::Backends::GBA#routine_statements). It is what lets a profile say which
    # lines of any routine its time went to (Diagnostics::RoutineLines). +missed_routine_parts+ is
    # the same for the routines that missed the quick memory, at the addresses they run from.
    # +func_spans+ is the byte span of each routine's code, counted from where the code starts in
    # the cartridge, and +number_tables+ the part of a span that is a table of numbers the routine
    # reads and not instructions, and +statement_spans+ where each statement's code is and what wrote it
    # (see Diagnostics::FuncDumper, which lists a routine from them).
    # +sound_clock_places+ is, by name, where the processor reaches each place the sound driver's
    # clock is checked by, each name's addresses as the console runs them
    # (GBA#sound_clock_addresses).
    # +sound_player+ is where the cartridge's sound player keeps what it is playing, and the names
    # of the songs and sound effects it knows only by number (SoundPlayer). It is what lets a
    # running cartridge be asked which effect it started on a frame and which song it is on, by
    # name. nil for a game that plays neither.
    class BuildRecord < Data.define(:source_program, :placement, :var_addresses, :loop_shapes,
                                    :palette_entries, :column_stretches, :compression,
                                    :build_options, :findings, :emitted, :routines, :video_memory,
                                    :roomy_memory, :timer_handlers, :sound_clock_places, :voices, :sound_drops,
                                    :sprite_slots, :sprite_offsets, :sprite_pictures, :sprite_pose_choices, :streamed_sprite_pose_vars,
                                    :video_copies, :late_pages, :lists, :sprite_runs, :scene_sets,
                                    :missed_routine_parts, :colors_short, :sprite_turns, :held_sprites,
                                    :runtime, :data_assets, :gap_ends, :routine_statements, :func_spans, :number_tables, :statement_spans,
                                    :sound_player, :pass_waits,
                                    :unkept_variables)
      def initialize(findings: [], emitted: nil, routines: {}, video_memory: nil,
                     roomy_memory: nil, timer_handlers: {}, sound_clock_places: nil, voices: nil, sound_drops: nil,
                     sprite_slots: {}, sprite_offsets: {}, sprite_pictures: {}, sprite_pose_choices: {}, streamed_sprite_pose_vars: {},
                     video_copies: [], late_pages: [], gap_ends: [], lists: {}, sprite_runs: [], scene_sets: nil,
                     missed_routine_parts: {}, routine_statements: {}, colors_short: nil, sprite_turns: {}, held_sprites: nil, runtime: {},
                     data_assets: [], func_spans: {}, number_tables: {}, statement_spans: [], sound_player: nil,
                     pass_waits: nil, unkept_variables: [], **rest)
        super
      end

      # One piece of data in the cartridge (see +data_assets+): +at+ is the byte it starts at in the
      # file, +size+ how many bytes it takes there (packed, when it is), +codec+ is :lz77, :rle or
      # :none, and +unpacked_size+ how many bytes it is once unpacked.
      DataAsset = Data.define(:name, :at, :size, :codec, :unpacked_size)

      # Where the processor reaches each place the sound driver's clock is checked by (+marks+, each
      # name's addresses), where the interrupt routine begins (+enters+), and the kind of raise the
      # clock's interrupt is (Core#take_raises).
      SoundClockPlaces = Data.define(:marks, :enters, :raise_kind)

      # Where the processor reaches each place a pass of the game ends at (+pass_waits+): the
      # instruction that waits for the screen (+begun+), the first one after it wakes (+woke+), and
      # the loop a halted game stays in (+halted+). A pass that shows its page late goes to +woke+
      # without waiting. +scene_set+ is whether one of them is in a routine that shares its place in
      # the quick memory with others, where an address says too little.
      PassWaits = Data.define(:begun, :woke, :halted, :scene_set)

      # Where a game that lends groups of sprite colours counts the sprites that found none
      # (+count_at+) and keeps the number of the last list that found none (+list_at+), and which
      # sprites and pools wear each list, by its number (+wearers+).
      ColorsShort = Data.define(:count_at, :list_at, :wearers) do
        # The names of the sprites and pools that wear the list numbered +number+.
        def wearers_of(number) = wearers.fetch(number, [])
      end

      # Where a game keeping more rows than the console's table notes which of them each of the
      # console's rows holds, and where it counts the rows left out (see +held_sprites+).
      HeldSprites = Data.define(:came_from, :left_out_at) do
        # Which of the copy's rows the console's row +slot+ holds, the block reading two bytes of the
        # cartridge's memory at an address.
        def row_in_copy(slot) = yield(came_from + (slot * 2))
      end

      # Where a game's sound player keeps what it is playing (see +sound_player+).
      #
      # +effect_states+ is, for each sound effect, the address of the word saying what it is doing,
      # by the effect's name: a state of +asked_states+ is the game asking for it, and
      # +sounding_state+ is the player starting it. +song_playing+ is the address of the number of
      # the song the player is on, 0 for none, and +song_wanted+ the address of the number the game
      # last named; each nil in a game with no songs. +songs+ is each song's name by its number.
      # +started_here+ is where a player that only ever changes its words as it wakes counts the
      # sounds the game started where it asked (`now:`), or nil for one the game writes to.
      SoundPlayer = Data.define(:effect_states, :asked_states, :sounding_state, :song_playing, :song_wanted,
                                :songs, :started_here) do
        def initialize(started_here: nil, **rest) = super
      end

      # Where each scene's own routines run, for a game whose quick memory is swapped as a scene
      # takes over (see IR::Backends::GBA::SceneQuickMemory). Scenes' sets share one room, so an
      # address there is a different routine depending on which sets are in — and +routines+,
      # which can hold one place per routine, gives such a routine the place it sits in the
      # cartridge. +loaded_at+ is the address of the word saying which sets are in, a bit for
      # each set by its number; +scenes+ each scene's set number, and +routines+ each set's
      # routines where they run while it is in.
      SceneSets = Data.define(:loaded_at, :scenes, :routines)

      # The routines and where they run with the sets of +loaded+ in, a bit for each set by its
      # number: those sets' own at their places in the quick memory, every other routine where
      # +routines+ puts it. Sets that are in together never overlap, so neither do their routines.
      def routines_with_sets(loaded)
        return routines unless scene_sets

        scene_sets.routines.select { |number, _| loaded[number] == 1 }.values.reduce(routines) { |all, set| all.merge(set) }
      end

      # One sprite's turn at a place (see +sprite_turns+): +at+ is the address of the value the
      # scenes' variable held when the table was last written for a change of scene, and the
      # sprite is in the place while that holds +value+. +pose_var+ is where a sprite keeping
      # one frame at a time records which pose it is showing (see +streamed_sprite_pose_vars+), or
      # nil. +pictures+ names its pictures as +sprite_pictures+ does, empty past its first place,
      # and +choices+ are its keys that hold more than one pose, as +sprite_pose_choices+ gives them.
      SpriteTurn = Data.define(:at, :value, :name, :offsets, :pose_var, :pictures, :choices)

      # One of the poses a row could be holding where several share what the row holds (see
      # +sprite_pose_choices+): the +picture+ it names, nil past a sprite's first place, its
      # number among the sprite's poses, +pose+, and how far along the build moved it, +dx+
      # and +dy+.
      PoseChoice = Data.define(:picture, :pose, :dx, :dy)

      # One place's keys that several poses share (see +sprite_pose_choices+): +keys+ gives the
      # PoseChoices for each, and +pose_from+ is the sprite's pose as the program works it out,
      # an IR value node of numbers, variables and fixed slots of lists the cartridge keeps, or
      # nil where it is worked out some way a reader cannot follow.
      PoseChoices = Data.define(:pose_from, :keys)

      # One run of the sprite table drawn in an order the game works out: +order+ is the address
      # of its order, and +homes+ is each of its sprites' own first place and how many places it
      # takes, in the order the order counts them.
      SpriteRun = Data.define(:order, :homes) do
        # Which sprite's own place each place of the run holds now, as { place => own place },
        # the block +byte_at+ reading a byte of the cartridge's memory at an address.
        def own_places(&byte_at)
          at = homes.map(&:first).min
          (homes.length - 1).downto(0).each_with_object({}) do |turn, found|
            first, pieces = homes.fetch(byte_at.call(order + turn))
            pieces.times do |piece|
              found[at] = first + piece
              at += 1
            end
          end
        end
      end

      # The two routines a program has no name for: the frame's own body, and the one the
      # console jumps into when the display or a timer announces something.
      FRAME_ROUTINE = IR::Backends::RoutineNames::FRAME
      IRQ_ROUTINE = IR::Backends::RoutineNames::INTERRUPT

      # Whether the frame's own body was kept in the console's quick memory. It is the single
      # most valuable thing to keep there — where nearly all of a frame's time goes — so a
      # guardrail asks, and so does anything reporting on the build.
      def frame_in_quick_memory? = placement ? placement.funcs.include?(FRAME_ROUTINE) : false
    end
  end
end
