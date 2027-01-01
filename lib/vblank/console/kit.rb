# frozen_string_literal: true

require_relative "variant"

module VBlank
  module Console
    # Which parts of the library serve each console, asked of one place.
    #
    # A game is built, checked, read back and tested the same way whichever console it is for,
    # and at a handful of points the console decides how: which build makes its cartridge, which
    # kind of cartridge that is, which reader plays it back, what a verb does on it. Each of those
    # points used to ask "is it the Color?" for itself, so a console added meant finding every one
    # of them, and every one's "no" meant the Advance. Here each console has one kit naming them
    # all, and a part of the library that needs to know asks Console.for(name) and uses what it is
    # handed. A console is added by describing it and giving it a kit, here and nowhere else.
    #
    # A kit names parts and does none of their work: each is its own module's, named here and
    # asked for when a build or a reader needs it, which is long after every module is loaded.
    #
    # What every kit answers:
    #
    #   description             what a game can tell about the console (Console::Description)
    #   answers                 what each verb does on it (Console::Answers): works, or refused
    #   answers_page            those answers written out for the reader, with anything the page
    #                           says of the console's build (what the Color's does not make yet)
    #   builder                 what makes its cartridge (Cartridge::AdvanceBuild, say). It answers
    #                           build(request), the cartridge from a checked program and a
    #                           Cartridge::BuildRequest; and cartridge_for(program, title:), the
    #                           cartridge for a program alone, which is what a test plays
    #   console_settings        the names of the console settings its build reads (build settings
    #                           only some consoles have, such as the Advance's `stack_room:`); none
    #                           for most
    #   refuse_unusable_settings!(said)
    #                           refuses a value of one of those its build cannot use
    #   cartridge               the kind of cartridge that is (below)
    #   reading                 the module that gives the one reader (Diagnostics::Verifier) the
    #                           questions only its way of keeping things answers, when the reader
    #                           is made over one of its cartridges (Diagnostics::AdvanceReading,
    #                           say). Every one has palette (a Verifier::PaletteLayout, how its
    #                           colours are laid out) and SAVE_FILE (a Verifier::SaveFileLayout,
    #                           where its save memory ends in the emulator's file), and gives
    #                           passes and sprites(name), and a private watch_passes! the reader
    #                           calls before the first frame. A question its cartridges cannot
    #                           answer (the Advance's registers, say) is not in it, so a reader
    #                           over one of them does not have it
    #   measured_builds?        whether its build is measured by running it, which is what chooses
    #                           what goes in a quick memory, and what its cartridge reports of
    #                           packing and placement
    #   compared_side_by_side?  whether two of its cartridges can be compared side by side
    #                           (Playthroughs::Comparison, at the console's screen size): one the
    #                           reader plays whose screen is the size its description gives
    #   sprite_sizes_set_by_game?
    #                           whether its game sets the sizes its sprites come in, in a register,
    #                           so its sprite_boxes take two sizes to use over the ones it set
    #   has_keyboard?           whether a test, a film or a tape can press the keys of a PC keyboard
    #                           (IR::Buttons::KEYBOARD_NAMES) in its programs
    #   open_core(path, save_dir:)
    #                           the emulator its cartridges play in, opened on a cartridge file
    #   save_file_extension     how that emulator names the file it keeps battery-backed RAM in
    #   open_probe(cartridge, path, save_dir:, multitap:)
    #                           a running cartridge as the one reader asks of one, with the
    #                           console's adapter for more controllers in its second port if asked.
    #                           +cartridge+ is what the reader holds and +path+ the file it was written
    #                           as, so a console whose cartridge says how it is played (a DOS program
    #                           that is only a file plays from its own folder) can read that off it
    #   multitap_name           that adapter's name (a Super Multitap, a Team Player), or nil
    #   multitap_available?     whether the console has one
    #   reads_back_sprites?     whether the reader can say whose each sprite is (`sprites`), and
    #                           refuse_unreadable_sprites!, the plain refusal where it cannot
    #   dumps_ir?               whether `vblank build --format ir` can write its games
    #   routine_lister          what lists a routine of its cartridges (`dump_func`), or nil
    #   arm_listing?            whether `vblank build --dump-arm` can list its cartridges' ARM
    #   routine_map_beside_cartridge?
    #                           whether its cartridge keeps no names of its routines, so a build
    #                           writes a routine map beside it for `profile`
    #   inspector              what prints one of its cartridges' header and first instructions
    #                           (`vblank inspect`), or nil for a console with none yet
    #   words_at_any_address?   whether its processor reads a value of two or more bytes at any
    #                           address, an odd one included, and keeps it low byte first
    #   high_byte_first?        whether its processor keeps a number's high byte at the lowest address
    #   original_formats        how its games keep tiles, colours and numbers (OriginalFormats),
    #                           which a port of one reads its data pack in; nil for none
    #
    # What every console's cartridge answers, whichever kind it is, and all a caller that has not
    # asked which console it is for can ask of one:
    #
    #   console                    the name of the console it is for (also asked of its class)
    #   buffer, size               its bytes, and how many there are
    #   header_title               the title field of its header, as the header holds it
    #   write(path)                its bytes, written to +path+
    #   built                      what the build worked out about it, or nil
    #   source_program             the checked program it was built from
    #   var_addresses              where the build put each of the game's variables
    #   profile(format:, out:, frames:, settle:, keys:, scene:, from:)
    #                              where its frames went, run in the emulator
    #
    # and its class answers header?(bytes), whether +bytes+ are a cartridge of its kind, and
    # title_field_of(bytes). Anything else one kind has (the Advance's ROM#placement, say) is
    # asked only by code that already knows which console it holds.
    class Kit
      attr_reader :description

      def initialize(description)
        @description = description
        freeze
      end

      def name = description.name
      def title = description.title
      def measured_builds? = false

      # Loads the build that lowers this console's games, where it is not loaded yet
      # (IR::Backends.console_build). The Advance's loads with the library.
      def load_lowering = nil

      # What a checked run of the console (#checked_run) does not compare yet, in words that end a
      # sentence, or nil where it compares it all.
      def uncompared_in_checked_run = nil

      # What a test is checked on where the run does not compare it all, in words that follow
      # "checked on its", or nil where it compares it all.
      def compared_in_checked_run = nil

      # Whether the console's build makes +program+'s mixed sound in the blank's handler, where the
      # console would otherwise make it at the display's first line
      # (Description#mix_lines_before_blank): the game's rows are fed to the display by its per-line
      # interrupt, and a mix at the first line would hold the bend for every line it lasts. The
      # interpreter asks here (IR::SoundTimeline.of), so its mix is made where the cartridge's is;
      # a test holds the two to one answer (test_sound_mix_placement.rb).
      def sound_mixes_in_blank_handler?(_program) = false

      # Whether the console's build hands +program+'s sound requests to its sound program at the
      # pass's end, on a console whose description says it does so
      # (Description#sound_requests_wait_for_pass_end). A console whose build keeps another way for
      # some games answers for each game. The interpreter asks here (IR::SoundTimeline.of), so it
      # stamps a request where the cartridge hears it.
      def holds_sound_requests_to_pass_end?(_program) = true

      # The wakes a second a build message asks for in place of +rate+
      # (IR::Guardrails::Checks::SoundDriverRateTooFine): the nearest to it that this console's
      # builds take, at most +most+ a second and fast enough for +program+'s ticks. A whole number
      # of wakes is one every build counts, so a rate too slow is answered with one.
      def sound_rate_near(rate, program, most:)
        near = [rate, Rational(most)].min
        fewest = fewest_sound_wakes(program)
        near < fewest ? Rational(fewest) : near
      end

      # The rates this console's builds take for +program+, up to +most+ wakes a second, in a
      # build message's words; nil where none keeps up with its ticks.
      def sound_rate_range_text(program, most:)
        fewest = fewest_sound_wakes(program)
        "a whole number from #{fewest} to #{most}" if fewest <= most
      end

      # The most ticks of a song or effect one wake of the sound driver walks, or nil for no limit.
      def wake_tick_limit = description.sound_most_ticks_a_wake

      # The fewest whole wakes a second, one at least, that keep up with +program+'s ticks.
      private def fewest_sound_wakes(program)
        ticks = IR::Tunes.fastest_driver_tick_rate(program)
        return 1 unless ticks && wake_tick_limit

        [(Rational(ticks) / wake_tick_limit).ceil, 1].max
      end

      # The wakes a second of a game that names no rate, where the console's own rate cannot hold
      # the ticks of +program+'s songs and effects; the console's own where it can.
      def default_sound_rate(_program) = description.sound_timer_rate

      # The `effects_at_once:` a game is given where it names none and the console's sound program
      # cannot start all +program+'s effects in one wake of its sound driver's timer, or nil to
      # leave it as it is.
      def effects_at_once_that_fit(_program) = nil

      # Whether the one reader (Diagnostics::Verifier) can say whose each sprite is in a running
      # cartridge of this console (`sprites`). Where it cannot, the reader refuses by
      # #refuse_unreadable_sprites!, so a test or a caller asks here first and the two never disagree.
      def reads_back_sprites? = true

      # The voices its emulator can play alone that play recordings (Playthroughs::HeardComparison
      # reads each of their sounds' pitch from its whole course). None where no recording is on a
      # voice of its own.
      def voices_playing_recordings = []

      # Whether every sound its chip makes is a recording, the notes of a song included.
      def every_voice_plays_recordings? = false

      # Whether one of those voices can play a chip's noise generator instead, which the console's
      # reader then answers (Diagnostics::Verifier#noise_voices).
      def recording_voices_play_noise? = false

      # A plain refusal of a question about sprites, for a console whose reader cannot answer it.
      def refuse_unreadable_sprites!
        return if reads_back_sprites?

        raise ArgumentError, "The Verifier cannot say whose each sprite is in a #{title} program yet. " \
                             "To fix this, read the picture's pixels instead, or play the game with the " \
                             "lowering's own headless run."
      end
      def compared_side_by_side? = false

      # Whether `vblank memory` can list what a game keeps in this console's memory
      # (Diagnostics::MemoryListing).
      def memory_listed? = true
      def arm_listing? = false
      def routine_map_beside_cartridge? = false
      def sprite_sizes_set_by_game? = false
      def inspector = nil

      # How its games keep their tiles, colours and numbers (OriginalFormats), which a port of one
      # of them reads its original's data in (Original::Slot); nil for a console VBlank reads no
      # original of yet.
      def original_formats = nil

      # Whether its processor reads a number of two or more bytes at any address. The ARM of the
      # Advance and the MIPS of the PlayStation read two bytes only at an even address and four only
      # at a multiple of four, and the 68000 of the Genesis reads either at any even address
      # (#value_alignment), so a game for them never keeps one anywhere else, and a read anywhere
      # else is a wrong address. The Color's SM83 and the Super Nintendo's 65816 fetch a byte at a
      # time and read a word at any address, so their games keep words at odd ones, and three-byte
      # numbers besides (the 65816's long addresses). Both keep the low byte first.
      def words_at_any_address? = false

      # Whether its processor keeps a number's high byte at the lowest address: the 68000 of the
      # Genesis does; the ARM, the SM83, the 65816 and the MIPS keep the low byte there.
      def high_byte_first? = false

      # The boundary a value of +bytes+ BYTES MUST START ON for its processor to read it whole: its
      # own size on the ARM and the MIPS, which read four bytes only at a multiple of four.
      def value_alignment(bytes) = bytes

      # The emulator core its cartridges play in, opened on a cartridge file
      # (Diagnostics::Emulator), and how the file the core keeps battery-backed RAM in is named
      # beside the cartridge's own.
      def open_core(path, save_dir:) = Diagnostics::Emulator.open(path, save_dir: save_dir)
      def save_file_extension = ".sav"

      # The file the core opens for +cartridge+ written as +path+: the cartridge file itself, unless the
      # console's games can be written as more than one file (a PlayStation game on a disc).
      def played_path(_cartridge, path) = path

      # Every file +cartridge+ written as +path+ is: the cartridge file alone, unless the console's
      # games can be written as more than one.
      def files_written(_cartridge, path) = [path]

      # Where the save memory is in that file for +cartridge+ (a Verifier::SaveFileLayout): the
      # reading's SAVE_FILE, unless one kind of the console's boards keeps it elsewhere.
      def save_file_of(_cartridge) = reading::SAVE_FILE

      # A running cartridge as the one reader asks of one (Diagnostics::Verifier), opened on a
      # cartridge file, and what that file is called. +multitap+ plugs the console's adapter for
      # more controllers into its second port (#multitap_name), which a console with none refuses.
      def open_probe(_cartridge, path, save_dir:, multitap: false)
        refuse_missing_multitap! if multitap
        Diagnostics::Emulator.probe(path, save_dir: save_dir)
      end

      # Whether the keys of a PC keyboard can be pressed in its programs: only a computer's.
      def has_keyboard? = false

      # The adapter that plugs into the console's second port and takes the third and fourth
      # players' controllers, by its maker's name, or nil for a console with none.
      def multitap_name = nil

      # Whether the console has an adapter for more controllers (#multitap_name).
      def multitap_available? = !multitap_name.nil?

      # A plain refusal of `multitap:` for a console with no such adapter.
      def refuse_missing_multitap!
        return if multitap_available?

        raise ArgumentError, "`multitap: true` is set for a #{title} cartridge. A #{title} has no adapter for more " \
                             "controllers. To fix this, remove `multitap:`."
      end

      # The emulator its cartridges play in, loaded, and what answers questions about a whole screen
      # of its picture. The Advance and the Color play in libmgba, the Advance's emulator, whose C
      # extension answers those questions (Diagnostics::Emulator.screen_questions). Every other console
      # loads its own emulator alone and asks them in Ruby (Diagnostics::ScreenQuestions): a game for
      # it can have no Advance's emulator built at all.
      def load_emulator! = Diagnostics::Emulator.load!
      def screen_questions = Diagnostics::Emulator.screen_questions

      # Which build of that emulator is loaded, as a fingerprint: a snapshot of a console is that
      # emulator's own, and is kept under it (Playthroughs::SnapshotCache).
      def emulator_build = Diagnostics::Emulator.advance_build

      # Whether a snapshot of the console would leave out save memory +cartridge+ keeps, so a
      # console put back from one holds the save it was switched on with, not what the game wrote
      # since. libmgba's and bsnes's states hold the cartridge's save memory.
      def snapshot_leaves_out_save_memory?(_cartridge) = false

      # How many frames the emulator's sound takes to come back to what it would have been after a
      # snapshot is put back. A sound comparison started from a snapshot (Playthroughs::HeardComparison)
      # takes the snapshot that many frames before its start and plays them unheard, so the frames
      # it hears are not the emulator catching up. libmgba's state, with what ruby-gba-emulator
      # keeps beside it, gives the sound back sample for sample: none.
      def frames_sound_settles_after_load = 0

      # Whether `vblank build --format ir` can write its games (IR::Dump builds the Advance's
      # cartridge, so only the Advance's).
      def dumps_ir? = false

      # What lists a routine of its cartridges (`dump_func`) through a build that goes by the kit,
      # or nil for none. The Advance's own build lists its routines itself.
      def routine_lister = nil

      # The console settings its build reads, by name (none, for most), whether +setting+ is one of
      # them, and the refusal of a value in +said+ (a setting's name to its value) the build cannot use.
      def console_settings = []
      def console_setting?(setting) = console_settings.include?(setting)
      def refuse_unusable_settings!(_said) = nil

      # The variants of this console a build can ask for (Console::Variant), by name: none, for most.
      def variants = {}

      # The sizes its build can draw a sprite's pieces at, as [width, height] in pixels, the one a
      # game gets when it names none first; nil for a console whose build draws a sprite whole. A
      # console that draws a sprite as pieces of its sprite table draws all of them one size at a
      # time, so a game names one where it names its consoles (`sprite_piece_size:`).
      def sprite_piece_sizes = nil

      # The sprite pieces its build made of each picture of +program+, where the build chooses them
      # in ways the console's rule for cutting a picture cannot see (IR::Backends::SpriteLines
      # .pieces_built says the shape); nil for a console whose build cuts every picture by the rule.
      def sprite_pieces_built(_program) = nil

      # Whether its build cuts sprite pictures in ways the console's rule cannot see
      # (#sprite_pieces_built), so a check that needs the cuts runs after the build rather than
      # build the game to learn them (IR::ProgramChecks.findings_before_build!).
      def build_cuts_sprite_pictures? = false

      # The rows, [top, bottom] from +image+'s top, that the pieces of it can stand on: the whole
      # squares of its grid where no build cuts it another way.
      def sprite_cut_lines(image) = [0, (image.height + 7) / 8 * 8]

      # Whether a collection the game marks cold (`fast: false`, or a pool too big to share the
      # work memory) IS KEPT IN THE ROOMIER MEMORY ALONE. Where it is, those collections must fit
      # that memory on their own, which the build's memory check counts (Checks::IwramBudget).
      # False where the build places every collection itself and reads no such mark.
      def cold_collections_kept_roomier? = false

      # What its build keeps in the roomier memory for itself for +program+, read before it is
      # lowered, each with a label and its bytes, for the same check to count against what the
      # game's collections may use there. Empty where nothing of the build's is counted there.
      def roomier_memory_reserved(_program) = []

      # One thing its build keeps in work memory for itself because of what a game uses: a plain
      # +label+ and its +bytes+.
      WorkReservation = Data.define(:label, :bytes)

      # What its build keeps in the one work memory for itself for +program+, for the same check to
      # count against what the game's own lists and variables may use there: the items of the same
      # kind #roomier_memory_reserved gives. Empty where nothing optional is counted.
      def work_memory_reserved(_program) = []

      # Does this console's build keep some variables narrower than a word? Where it does, the memory check counts a
      # variable by #variable_bytes once the whole words are too many.
      def narrows_variables? = false

      # How many bytes the variables +names+ of +program+ take in this console's build: a word each (4 bytes).
      def variable_bytes(_program, names) = names.size * 4

      # The variables of +program+ this console's build keeps narrower than a word because every
      # number they hold is proven to fit, each with its width (:byte or :half). Asked before the
      # build gives copies that are never alive together one variable (IR::SharedSlots), since a
      # variable is as wide as the widest number put in it. +masked_lists+ is the lists of
      # `width: :unsigned_half`, whose every number a statement added later cuts to 0..65535. None
      # here.
      def proven_widths(_program, masked_lists: []) = {}

      # The lists of +program+ that this console's build keeps in narrower slots than declared, each
      # with its slot's width. None here.
      def list_widths(_program) = {}

      # How many bytes one list of +capacity+ slots of +width+ takes in its build, for the same
      # check: its slots and two words of its own (where it starts and how full it is). +ring+
      # marks a list the game shifts from (#ring_lists), which a build may lay out its own way.
      def list_bytes(capacity, width, ring:) = (capacity * IR::Build::ELEMENT_BYTES.fetch(width)) + (2 * 4)

      # The lists +program+ shifts from, whose build may lay them out as a ring: none counted apart here.
      def ring_lists(_program) = Set.new

      # The names of lists +program+ declares that this console's build never lays out in work memory, so
      # the check counts no bytes for them. None here.
      def lists_not_laid_out(_program) = Set.new

      # +size+, when this console's build draws pieces that size; a plain refusal when it does not.
      def refuse_unusable_sprite_piece_size!(size)
        sizes = sprite_piece_sizes
        unless sizes
          raise ArgumentError, "sprite_piece_size: names a size for the #{title}, and a #{title} draws each sprite " \
                               "whole, not in pieces. To fix this, remove :#{name} from sprite_piece_size:."
        end
        return size if sizes.include?(size)

        said = sizes.map { |w, h| "#{w}×#{h}" }
        raise ArgumentError, "sprite_piece_size: #{size.inspect} is not a size of sprite piece. A #{title} draws sprite " \
                             "pieces #{said.join(' or ')}. To fix this, use one of those, like " \
                             "`sprite_piece_size: { #{name}: #{sizes.last.inspect} }`. Or remove :#{name}, and the " \
                             "pieces are #{said.first}."
      end

      # The variant +name+ names, or nil for the console as it is (NO_VARIANT, or no name). A name
      # this console has no variant by is refused, naming the ones it has.
      def variant(name)
        unless name.nil? || name.respond_to?(:to_sym)
          raise ArgumentError, "The #{title} takes one variant at a time, and got #{name.inspect}. To fix this, name " \
                               "one variant for #{self.name}, or leave it out."
        end
        return nil if name.nil? || name.to_sym == NO_VARIANT

        variants.fetch(name.to_sym) do
          known = variants.keys.map(&:inspect)
          has = known.empty? ? "It has no variants" : "Its variants are #{known.join(', ')}"
          raise ArgumentError, "The #{title} has no variant named #{name.inspect}. #{has}. To fix this, name one " \
                               "of those, or leave the variant out."
        end
      end

      # What a game can tell about this console with the variant +name+: its description, with the
      # variant's limits.
      def described_as(name) = variant(name)&.apply(description) || description
    end

    # The Game Boy Advance's.
    class AdvanceKit < Kit
      # The Advance's build mixes in the blank's handler for a game whose rows are fed by the
      # display's per-line interrupt (IR::Backends::GBA#mixes_at_first_line?).
      def sound_mixes_in_blank_handler?(program) = IR::Backends::GBA::BendForm.interrupts_rows?(program)

      # A game laid out for the Game Boy Color's screen, on the Advance.
      #
      # A game written for the Color's 160×144 can be built for the Advance's 240×160 without a
      # second copy of it: `consoles: %i[gbc gba], variants: { gba: :color_screen }`. The Advance
      # shows the game's picture at its own size in the middle of the screen, with a border round
      # it in the 40 columns either side and the 8 rows above and below. That is what an Advance
      # does with a Color cartridge, and no whole-number scale fits 160×144 into 240×160.
      #
      # Why a variant, and not a new setting. A variant is already "this console, with some of what
      # a game can tell about it changed" (Console::Variant): here the screen is the Color's size,
      # so `screen_width` and `screen_height` answer 160 and 144 in the Advance's build, the checks
      # lay the game out against that, and the interpreter plays it on a 160×144 screen. The build
      # reads `whole_screen_size` and draws the border. `vblank build --variant`, `game.program(
      # console:, variant:)` and the rest already carry a variant to every build, so nothing new is
      # plumbed through them. A game that names no variant builds the same bytes as before.
      #
      # What else changes: the border is drawn with the console's own sprites, so the game has
      # that many fewer (BORDER_SPRITES); and a background held to a box is refused, since the box
      # and the border would both need the display's windows. The desktop, web and Ruby builds show
      # the whole 240×160 with the border round the game (rg_screen_framed), so the desktop build
      # plays the Advance's start-up before it as for any Advance game.
      BORDER_SPRITES = 32

      COLOR_SCREEN = Ractor.make_shareable(
        Variant.new(name: :color_screen, title: "a Game Boy Color's screen in a border",
                    changes: { screen_width: COLOR.screen_width, screen_height: COLOR.screen_height,
                               sprites: ADVANCE.sprites - BORDER_SPRITES, background_box: nil,
                               whole_screen_size: ADVANCE.screen_size.freeze },
                    build: {},
                    note: "a game laid out for the Game Boy Color's 160×144 screen, shown at its own size " \
                          "in the middle of the Advance's, with a border round it")
      )

      ADVANCE_VARIANTS = Ractor.make_shareable({ color_screen: COLOR_SCREEN })

      def variants = ADVANCE_VARIANTS

      def answers = Answers::Advance
      def answers_page = answers.reference
      # The settings only the Advance has, by the name each is set with; what each does is told
      # beside its build (Cartridge::AdvanceBuild). Kept here, not there, since the settings are
      # asked of every build, a data pack's unpacking among them, which never builds a cartridge.
      CONSOLE_SETTINGS = %i[code maker fast_cartridge fast_code stack_room profile].freeze

      def builder = Cartridge::AdvanceBuild
      def checked_run = IR::Backends::GBA::CheckedRun
      def uncompared_in_checked_run = "the picture, the sprites and the sound"
      def compared_in_checked_run = "numbers and saves"
      def console_settings = CONSOLE_SETTINGS
      def refuse_unusable_settings!(said) = Cartridge::AdvanceBuild.refuse_unusable_settings!(said)
      def cartridge = Cartridge::ROM
      def reading = Diagnostics::AdvanceReading
      def voices_playing_recordings = %i[sample_a sample_b] # The two outputs its mixer's recordings come out of
      def dumps_ir? = true
      def measured_builds? = true
      def compared_side_by_side? = true
      def arm_listing? = true
      def routine_map_beside_cartridge? = true
      def inspector = Diagnostics::Inspector
      def original_formats = Hardware::ORIGINAL_FORMATS

      # Its lowering keeps a cold collection in the roomy memory whatever room the quick one has
      # (IR::Backends::GBA::Lists#place_list), and keeps its own sound, save and background buffers
      # there (IR::Backends::GBA::Roomy.reserved_by_build says which it can count before lowering).
      def cold_collections_kept_roomier? = true
      def roomier_memory_reserved(program) = IR::Backends::GBA::Roomy.reserved_by_build(program)

      # A list is laid out as the lowering lays it out (GBA::Lists#register_list): a ring's slots
      # rounded up to a power of two, and a word for each counter it keeps.
      def list_bytes(capacity, width, ring:) = IR::Backends::GBA::Lists.reserved_bytes(capacity, width, ring: ring)
      def ring_lists(program) = IR::Backends::GBA.shifted_lists(program)
    end

    # The kit of a console whose cartridge is made by a lowering of its own, and checked by a run of
    # its own: a test run plays that cartridge in the emulator and holds it to the interpreter after
    # every pass. What such a console has besides the rest:
    #
    #   lowering     the backend that lowers a program to its cartridge (IR::Backends::GBC, say),
    #                which answers build(program, title:)
    #   checked_run  the checked run that plays one of its cartridges against the interpreter
    #                (that lowering's CheckedRun), which a test run's player is made from
    #                (Testing::CartridgeCheckedPlayer)
    #
    # Its build is the one every such console shares (Cartridge::LoweredBuild), handed this kit.
    class LoweredKit < Kit
      def builder = Cartridge::LoweredBuild.new(self)
      def checked_run = lowering::CheckedRun
      def load_lowering = lowering
    end

    # The Game Boy Color's.
    class ColorKit < LoweredKit
      def answers = Answers::Color

      # A wake keeps its song's and effects' whole ticks in a byte (DriverTimer). Written here, not
      # read from there: a data pack is made with this file and not with the Color's build.
      def wake_tick_limit = 255
      def answers_page = answers.reference(not_yet: IR::Backends::GBC::Lowering::NOT_LOWERED_YET)
      def lowering = IR::Backends.console_build(:GBC, title: title)
      def cartridge = Cartridge::GBCROM
      def reading = Diagnostics::ColorReading
      def routine_lister = Diagnostics::SM83Listing
      def sprite_piece_sizes = GBCHardware::SPRITE_PIECE_SIZES
      def compared_side_by_side? = true
      def words_at_any_address? = true
      def original_formats = GBCHardware::ORIGINAL_FORMATS

      # What the runtime keeps only for a game that uses a feature: the color tables of a fade,
      # a recording's player, a status bar's place and the rest (IR::Backends::GBC::WorkReservations
      # says which, and which it cannot size before the game is laid out).
      def work_memory_reserved(program) = IR::Backends::GBC::WorkReservations.reserved_for(program)

      def narrows_variables? = true

      # The lists of a group of `tile_pictures`, which the Color's build never makes: it copies each picture
      # straight from the cartridge (GBC::Lowering::TileRuns).
      def lists_not_laid_out(program)
        program.walk.filter_map { |node| node.list if node.kind == :tile_run && node.held_in }.to_set
      end

      # A variable the game declared narrow, or that the build shows only ever holds a byte or two
      # (IR::Backends::GBC::NarrowVariables), is kept in that many bytes; any other in four. The shown ones are
      # read from the program as the game wrote it, so a number the build keeps for a game loop of its own, which it keeps
      # whole, is counted narrow here when it would be whole: the count is at most what the layout takes.
      def variable_bytes(program, names)
        narrow = IR::Backends::GBC::NarrowVariables.new(program)
        names.sum do |name|
          width = program.kept_width_of(name) || (:byte if narrow.bytes.include?(name)) || (:half if narrow.halves.include?(name))
          width ? IR::KeptWidths::BYTES.fetch(width) : 4
        end
      end

      def proven_widths(program, masked_lists: [])
        narrow = IR::Backends::GBC::NarrowVariables.new(program, masked_lists: masked_lists)
        narrow.bytes.to_h { |name| [name, :byte] }.merge(narrow.halves.to_h { |name| [name, :half] })
      end

      # The lists whose every number the build shows to fit a byte or two.
      def list_widths(program) = IR::Backends::NumberRanges.new(program).list_widths_with_unsigned
    end

    # The Super Nintendo's. Its cartridges play in bsnes rather than libmgba, through
    # ruby-snes-emulator, which keeps battery-backed RAM in a file of its own kind.
    class SNESKit < LoweredKit
      # The sound chip's eight voices, by the numbers its registers give them (fullsnes, "SNES APU
      # DSP Voices"): :voice0 to :voice7. Each plays a recording. Set here, not in the reader of a
      # running cartridge (Diagnostics::SNESProbe), since a data pack's key reads this file and
      # not that one.
      VOICE_NAMES = Ractor.make_shareable((0..7).map { |voice| :"voice#{voice}" })

      def answers = Answers::SNES

      # The numbers a byte holds, read with a sign or without. A copy of one shares a variable only
      # with other such copies: in one with a copy that fills all 16 bits, a sum worked out from it
      # is no longer proven to fit them, and is worked in 32.
      NUMBERS_OF_A_BYTE = (-0x80..0xFF)

      # A variable proven in 16 bits is kept in two bytes (IR::Backends::SNES::HalfVariables), and
      # one proven in NUMBERS_OF_A_BYTE is answered :byte, a class of its own to share in.
      def proven_widths(program, masked_lists: [])
        ranges = IR::Backends::NumberRanges.new(program, readings_whole: true, masked_lists: masked_lists)
        ranges.variables_within(IR::Backends::NumberRanges::HALF).to_h do |name|
          [name, IR::Backends::NumberRanges.inside?(ranges.variable(name), NUMBERS_OF_A_BYTE) ? :byte : :half]
        end
      end

      # Its sound program wakes on a timer of the sound unit, so a rate is that timer's counts a
      # second divided by a whole number of counts
      # (IR::Backends::SNES::Runtime::SoundProgram.timer_clock). It plays one tick a wake, so the
      # rate is also no slower than the fastest song or effect ticks.
      def sound_rate_near(rate, program, most:)
        a_second = SNESHardware::SOUND_TIMER_COUNTS_A_SECOND
        fewest = fewest_sound_timer_counts(most)
        counts = (a_second / Rational(rate)).round
        Rational(a_second, counts.clamp(fewest, [longest_sound_timer_counts(program), fewest].max))
      end

      def sound_rate_range_text(program, most:)
        fewest = fewest_sound_timer_counts(most)
        longest = longest_sound_timer_counts(program)
        return if longest < fewest

        "#{SNESHardware::SOUND_TIMER_COUNTS_A_SECOND} / Nr, with N a whole number from #{fewest} to #{longest}"
      end

      # A wake of the sound program walks one tick, so faster ticks take a faster timer.
      def default_sound_rate(program)
        sound_rate_near(description.sound_timer_rate, program, most: IR::Tunes.highest_interrupt_rate(description))
      end

      # The fewest counts between two wakes that keep them at +most+ a second or under.
      private def fewest_sound_timer_counts(most) = (SNESHardware::SOUND_TIMER_COUNTS_A_SECOND / Rational(most)).ceil

      # The most counts between two wakes that keep a tick a wake for +program+, and that the
      # timer can make.
      private def longest_sound_timer_counts(program)
        ticks = IR::Tunes.fastest_driver_tick_rate(program)
        return SNESHardware::SOUND_TIMER_MOST_COUNTS unless ticks

        [(SNESHardware::SOUND_TIMER_COUNTS_A_SECOND / Rational(ticks)).floor, SNESHardware::SOUND_TIMER_MOST_COUNTS].min
      end

      # One wake of its sound program must end inside the frame's budget
      # (IR::Backends::SNES::EffectWakeCost). A game whose effects fit as they are is left as it is;
      # one that keys them on a tick is capped too: effects asked in one pass key in one tick.
      def effects_at_once_that_fit(program)
        return if IR::Tunes.effects_at_once(program)
        return if program.walk.none? { |node| node.kind == :song }

        cost = IR::Backends::SNES::EffectWakeCost
        timer = IR::Backends::SNES::Runtime::SoundProgram.timer_clock(program)
        return if timer.nil? || cost.passed_over?
        return if cost.from_program(program, timer: timer).fits?

        cost.most_at_once_that_fits(program, timer: timer)
      end

      def answers_page = answers.reference(not_yet: IR::Backends::SNES::Lowering::NOT_LOWERED_YET)
      def lowering = IR::Backends.console_build(:SNES, title: title)
      def cartridge = Cartridge::SNESROM
      def reading = Diagnostics::SNESReading
      def voices_playing_recordings = VOICE_NAMES # Its sound chip plays nothing but recordings
      def recording_voices_play_noise? = true
      def open_core(path, save_dir:) = Diagnostics::Emulator.open_snes(path, save_dir: save_dir)
      def open_probe(_cartridge, path, save_dir:, multitap: false) = Diagnostics::SNESProbe.new(path, save_dir: save_dir, multitap: multitap)
      def multitap_name = "Super Multitap"
      def load_emulator! = Diagnostics::Emulator.load_snes!
      def emulator_build = Diagnostics::Emulator.snes_build
      # bsnes's output stage, between its sound chip and the samples it hands over, is not in its
      # state, so the first frame after a load is louder than the console made it. Two frames cover
      # it, measured in bsnes, and the number goes to nought once the stage is kept with the state.
      def frames_sound_settles_after_load = 2
      def screen_questions = Diagnostics::ScreenQuestions
      def save_file_extension = ".srm"
      # A game with no cartridge built (Playthroughs::UnbuiltGame) has no board to read, so its save
      # file is taken to be the plain board's.
      def save_file_of(cartridge) = cartridge.respond_to?(:buffer) ? reading.save_file_of(cartridge.buffer) : reading::SAVE_FILE
      def compared_side_by_side? = true
      # The game sets them in OBSEL, which bsnes hands over (SNESReading#sprite_boxes).
      def sprite_sizes_set_by_game? = true
      def words_at_any_address? = true
      def variants = SNES_VARIANTS
      def original_formats = SNESHardware::ORIGINAL_FORMATS
      # Its build cuts every sprite into 8×8 pieces and has no setting for bigger ones yet.
      def sprite_piece_sizes = [[8, 8]].freeze
      # Its build gives up squares of 16×16 where video memory has no room for them (SNES::Art).
      def sprite_pieces_built(program) = lowering.sprite_pieces_built(program)
      def build_cuts_sprite_pictures? = true

      # A side cut apart (IR::Backends::SpritePieces.staggered_cut) stands from the picture's lit
      # rows, so it can reach above or below the grid.
      def sprite_cut_lines(image)
        top, bottom = super
        lit = (0...image.height).select { |y| (0...image.width).any? { |x| image.drawn_at?((y * image.width) + x) } }
        return [top, bottom] if lit.empty?

        left_top, right_bottom = IR::Backends::SpritePieces.staggered_lines(*lit.minmax)
        [[top, left_top].min, [bottom, right_bottom].max]
      end

      # The chips a cartridge can carry that more than a handful of games used. The one-game chips
      # (the Cx4 of Mega Man X2 and X3, the S-DD1, the SPC7110, the ST010 and the rest) are left out
      # on purpose, and so is the DSP-1: an emulator needs a copy of the program built into that
      # chip, which is Nintendo's, so a homebrew cartridge has no use for it.
      #
      # Each chip's cartridge is a board of its own, not a plain cartridge with a different header
      # (Cartridge::SNESROM says what a Super FX board's header holds). +build+ names the board the
      # build lays the cartridge out for, and the build refuses a variant whose +build+ names none.
      SNES_VARIANTS = Ractor.make_shareable({
        superfx: Variant.new(name: :superfx, title: "a Super FX 2 chip",
                             # Its 64K of RAM is where it draws, and where the console's processor
                             # keeps a painted screen's picture: one page of 56K, so a painted screen
                             # keeps one page there as on a plain cartridge.
                             # Its save is the whole of the second bank of the chip's RAM.
                             changes: { roomier_memory_bytes: (120 + 64) * 1024,
                                        save_memories: SNES_SUPER_FX_SAVE_MEMORIES },
                             build: { board: :super_fx },
                             note: "the Super FX 2 (GSU-2), a 21 MHz processor of its own that draws into " \
                                   "the cartridge's RAM: Yoshi's Island, Doom, Star Fox 2"),
        sa1: Variant.new(name: :sa1, title: "an SA-1 chip",
                         # 128K of battery-backed RAM beside the console's work RAM.
                         changes: { roomier_memory_bytes: (120 + 128) * 1024 },
                         build: {},
                         note: "the SA-1, a 65816 at 10.74 MHz with RAM of its own: Super Mario RPG, " \
                               "Kirby Super Star, about 35 games")
      })
    end

    # The Sega Genesis's. Its cartridges play in Genesis Plus GX, through ruby-genesis-emulator,
    # which keeps no battery-backed RAM in a file of its own: a Genesis cartridge's save memory
    # is the emulator's save RAM, which the gem writes to a file as it shuts the core (SAVE_FILE).
    class GenesisKit < LoweredKit
      def answers = Answers::Genesis
      def answers_page = answers.reference(not_yet: IR::Backends::Genesis::Lowering::NOT_LOWERED_YET)
      def lowering = IR::Backends.console_build(:Genesis, title: title)
      def cartridge = Cartridge::GenesisROM
      def reading = Diagnostics::GenesisReading
      def voices_playing_recordings = %i[fm6] # The FM chip's sixth voice, which gives way to the recordings
      def open_core(path, save_dir:) = Diagnostics::Emulator.open_genesis(path, save_dir: save_dir)
      def open_probe(_cartridge, path, save_dir:, multitap: false) = Diagnostics::GenesisProbe.new(path, save_dir: save_dir, multitap: multitap)
      def multitap_name = "Team Player"
      def load_emulator! = Diagnostics::Emulator.load_genesis!
      def emulator_build = Diagnostics::Emulator.genesis_build

      # Genesis Plus GX starts its sound output again from silence as it loads a state, so the first
      # frames after are a click that falls away. Eight frames cover it with room to spare, measured
      # in Genesis Plus GX, and the number goes to nought once the output is kept with the state.
      def frames_sound_settles_after_load = 8

      # A game with a sound driver timer queues its requests to the pass's end; one with none does
      # so only where the blank interrupt moves its sound on, and keeps the first blank after the
      # pass starts where it plays recordings or runs the sound processor's driver
      # (IR::Backends::Genesis::Lowering::Sound.requests_held_by_blank?).
      def holds_sound_requests_to_pass_end?(program)
        IR::Backends::Genesis::Runtime::Wakes.wanted?(program) || IR::Backends::Genesis::Lowering::Sound.requests_held_by_blank?(program)
      end

      # Genesis Plus GX's state (state_save in its core/state.c) holds the work RAM, the Z80's, the
      # video and sound chips, both processors and the cartridge's mapper, and not the battery-backed
      # RAM, which the frontend reads apart. So a cartridge that keeps a save is one whose header
      # names that RAM ("RA" at 0x1B0, as Sega's own header lays it out) or, built here, one whose
      # game names save memory.
      def snapshot_leaves_out_save_memory?(cartridge)
        return true if cartridge.buffer.byteslice(0x1B0, 2) == "RA"

        program = cartridge.respond_to?(:source_program) && cartridge.source_program
        program ? IR::SaveLayout.named_by?(program) : false
      end
      def screen_questions = Diagnostics::ScreenQuestions
      def save_file_extension = ".srm"
      def compared_side_by_side? = true
      def original_formats = GenesisHardware::ORIGINAL_FORMATS
      # Its build cuts every sprite into 8×8 pieces and has no setting for bigger ones yet.
      def sprite_piece_sizes = [[8, 8]].freeze
      # The 68000 reads a word or a long word at any even address, and stops at an odd one.
      def value_alignment(bytes) = [bytes, 2].min
      def high_byte_first? = true
    end

    # The PlayStation's. Its programs play in Beetle PSX, through ruby-ps1-emulator. A program is a PS-X
    # EXE, and a game's saves will go on a memory card (the lowering does not make saves yet).
    class PS1Kit < LoweredKit
      def answers = Answers::PS1
      def answers_page = answers.reference(not_yet: IR::Backends::PS1::Lowering::NOT_LOWERED_YET)
      def lowering = IR::Backends.console_build(:PS1, title: title)
      def cartridge = Cartridge::PS1EXE
      def every_voice_plays_recordings? = true # Its sound chip plays nothing but recordings
      def reading = Diagnostics::PS1Reading
      def open_core(path, save_dir:) = Diagnostics::Emulator.open_ps1(path, save_dir: save_dir)
      def played_path(cartridge, path) = cartridge.played_path(path)
      def files_written(cartridge, path) = cartridge.files_written(path)
      def open_probe(_cartridge, path, save_dir:, multitap: false) = Diagnostics::PS1Probe.new(path, save_dir: save_dir, multitap: multitap)
      def multitap_name = "Multitap"
      def load_emulator! = Diagnostics::Emulator.load_ps1!
      def emulator_build = Diagnostics::Emulator.ps1_build
      def screen_questions = Diagnostics::ScreenQuestions
      def save_file_extension = ".srm"
    end

    # DOS's. Its programs play in DOSBox, through ruby-dos-emulator. A program is an MZ EXE, and a game's
    # saves go in a file beside it (IR::Backends::DOS::Runtime::Saving).
    class DOSKit < LoweredKit
      # WHAT A DOS GAME CAN ASK FOR besides the plain build, as variants
      # (`variants: { dos: :mode_x }`): the same PC and the same game. Two are screens of another
      # size. The card draws nothing for a game, so what changes is the picture's size, and with it
      # the memory a picture takes. The third is the plain screen in a 16-bit program. +build+ names
      # the video mode the program sets and builds its picture for, and how the program reaches
      # memory: :flat for 32-bit protected mode, :segmented for 16-bit real mode. The plain build is
      # mode 13h and :flat (IR::Backends::DOS::Screen).
      MODE_X = Variant.new(name: :mode_x, title: "Mode X, a 320 × 240 screen",
                           changes: { screen_width: 320, screen_height: 240,
                                      cycles_a_frame: DOSHardware::LINES_A_FRAME.fetch(:mode_x) * DOSHardware::DOTS_A_LINE },
                           build: { video_mode: :mode_x, memory: :flat },
                           note: "the VGA card with its four memory planes written one at a time, which " \
                                 "gives 320 × 240 pixels of 256 colours with square pixels")
      VESA_640X480 = Variant.new(name: :vesa_640x480, title: "a 640 × 480 screen",
                                 changes: { screen_width: 640, screen_height: 480,
                                            cycles_a_frame: DOSHardware::LINES_A_FRAME.fetch(:vesa_640x480) *
                                                            DOSHardware::DOTS_A_LINE },
                                 build: { video_mode: :vesa_640x480, memory: :segmented },
                                 note: "VESA mode 101h, 640 × 480 pixels of 256 colours, which the card's " \
                                       "memory shows in banks of 64K")
      # 16-bit real mode, DOS's own mode, for a PC with a 386 or for a memory manager or Windows
      # that has the machine in protected mode already. The screen is the plain one's. The program
      # reaches memory 64K at a time, so its code is held to 64K, and its pictures and tables
      # together to another (IR::Backends::DOS).
      SIXTEEN_BIT = Variant.new(name: :sixteen_bit, title: "a 16-bit program",
                                changes: {},
                                build: { video_mode: :mode_13h, memory: :segmented },
                                note: "the processor in 16-bit real mode, which reaches 64K of memory at a time, " \
                                      "so code is held to 64K, and pictures and tables to another")
      DOS_VARIANTS = Ractor.make_shareable({ mode_x: MODE_X, vesa_640x480: VESA_640X480, sixteen_bit: SIXTEEN_BIT })

      # The DOS build hands out no record of what it put where.
      def memory_listed? = false

      def variants = DOS_VARIANTS
      def answers = Answers::DOS
      def answers_page = answers.reference(not_yet: IR::Backends::DOS::Lowering::NOT_LOWERED_YET,
                                           parts_not_made: [IR::Backends::DOS::Lowering::VARIANT_PART,
                                                            IR::Backends::DOS::Lowering::Scenery::PART,
                                                            IR::Backends::DOS::Lowering::PART_FADE,
                                                            IR::Backends::DOS::Lowering::Light::PART_PARTLY_DARK,
                                                            IR::Backends::DOS::Lowering::Sound::PART_RECORDING_SHAPES,
                                                            IR::Backends::DOS::Lowering::Sound::PART_LONG_RECORDINGS,
                                                            IR::Backends::DOS::Music::PART])
      def lowering = IR::Backends.console_build(:DOS, title: title)
      def cartridge = Cartridge::DOSEXE
      def reading = Diagnostics::DOSReading
      def load_emulator! = Diagnostics::Emulator.load_dos!
      def screen_questions = Diagnostics::ScreenQuestions

      # DOSBox saves no state of the machine, so a DOS program has no snapshot to keep.
      # A snapshot is kept under the emulator's build, which is asked for first, so a run that
      # wants one is told so here, before anything is played or written.
      def emulator_build
        raise ArgumentError, "A DOS program has no snapshot, because its emulator cannot save the state of " \
                             "the machine. To start deep in the tape, remove `snapshots:`. The program " \
                             "is then played to the start."
      end

      # Its build is not measured (Kit#measured_builds?, left false): a program's code is one segment with no
      # quick memory to fill, so running the game would choose nothing. A profile is asked for by
      # `rom.profile` (Diagnostics::DOSProfiler), and works from the record the build keeps
      # (IR::Backends::DOS::Places), so no routine map is written beside the program either.

      # Held at its start, for a reader to release (Diagnostics::DOSMemory::START_GATE_AT). With a folder to
      # save in, the program's own folder is its drive, so the save file it keeps beside itself is there
      # for the reader afterwards.
      def open_core(path, save_dir:) = Diagnostics::Emulator.open_dos(path, hold: true, in_place: !save_dir.nil?)
      # A program VBlank built plays alone, as the file the reader wrote. A program it did not build
      # (a file without VBlank's signature in its header, Cartridge::DOSEXE.built_by_vblank?, which
      # counts one built before the signature as foreign) plays where it
      # lives, as DOS runs a program, so the files beside it are there for it.
      def open_probe(cartridge, path, save_dir:, multitap: false)
        refuse_missing_multitap! if multitap
        return Diagnostics::DOSProbe.new(path, save_dir: save_dir) if built_by_vblank?(cartridge)

        Diagnostics::DOSProbe.new(cartridge.path, built: false)
      end

      private def built_by_vblank?(cartridge)
        !cartridge.is_a?(Diagnostics::CartridgeFile) || Cartridge::DOSEXE.built_by_vblank?(cartridge.buffer)
      end

      # A DOS program draws its sprites in software, and the reader cannot yet say whose each one is.
      def reads_back_sprites? = false
      def has_keyboard? = true
      def save_file_extension = ".sav"
      # The 386 reads a number of any size at any address, low byte first.
      def words_at_any_address? = true
      def value_alignment(_bytes) = 1
    end

    KITS = Ractor.make_shareable({ gba: AdvanceKit.new(ADVANCE), gbc: ColorKit.new(COLOR),
                                   snes: SNESKit.new(SUPER_NINTENDO), genesis: GenesisKit.new(GENESIS),
                                   ps1: PS1Kit.new(PLAYSTATION), dos: DOSKit.new(DOS) })

    # What a game can tell about each console, by name.
    DESCRIPTIONS = Ractor.make_shareable(KITS.transform_values(&:description))

    # The kit for the console named +name+ (a Symbol or a String). A name no console has is
    # refused with the names there are.
    def self.for(name)
      KITS.fetch(name&.to_sym) do
        named = name.nil? ? "No console is named" : "There is no console named #{name.inspect}"
        *most, last = KITS.keys.map(&:inspect)
        raise ArgumentError, "#{named}. The consoles are #{most.join(', ')} and #{last}."
      end
    end

    # The layouts the games of the console named +name+ keep their data in, where VBlank reads them
    # (Kit#original_formats); nil for a console whose layout VBlank does not read, and for a name no
    # console has (a computer, an arcade board).
    def self.original_formats_of(name) = KITS[name]&.original_formats

    # Every console's kit.
    def self.kits = KITS.values

    # The words a refusal uses to say which consoles a game can name, from the kits, so a console
    # added is offered without a line changing here. +written+ goes before each list, as a game
    # writes it.
    def self.how_to_name_consoles(written: "")
      first, *others = kits
      more = others.map { |kit| "`#{written}%i[#{first.name} #{kit.name}]` for the #{kit.title} too" }.join(", or ")
      "`#{written}%i[#{first.name}]` for the #{first.title} alone, #{more}."
    end

    # Every console setting there is, by name: a build setting only some consoles have
    # (Kit#console_settings).
    def self.console_settings = kits.flat_map(&:console_settings).uniq

    # Of +values+ (a setting's name to its value, as a game or a build was given them), the
    # console settings that were given: the ones that are not nil.
    def self.console_settings_said(values) = values.slice(*console_settings).compact

    # A setting given for a console that does not have it is refused, rather than dropped: the author
    # asked for something the cartridge would not have.
    #
    # +said+ is the console settings that were given, by name, to their values
    # (console_settings_said); +consoles+ the consoles the game or the build is for; +title+ the
    # game's; and +named_in+ the keyword those consoles were named with (`consoles:` for a game,
    # `console:` for a build), so the fix says where to add one. A setting is refused when none of
    # +consoles+ has it, and a value when a console that has it cannot use it.
    def self.refuse_unusable_console_settings!(said, consoles:, title:, named_in:)
      kits = consoles.map { |name| self.for(name) }
      said.each_key do |setting|
        next if kits.any? { |kit| kit.console_setting?(setting) }

        holders = self.kits.select { |kit| kit.console_setting?(setting) }.map(&:description)
        raise ArgumentError, "`#{setting}:` is set for #{title}. Only #{Description.listed(holders)} " \
                             "#{holders.size == 1 ? 'has' : 'have'} this setting. #{title} is for " \
                             "#{Description.listed(kits.map(&:description))}. To fix this, remove `#{setting}:`. Or name " \
                             "#{holders.first.sentence_name} in `#{named_in}`."
      end
      kits.each { |kit| kit.refuse_unusable_settings!(said.slice(*kit.console_settings)) }
    end

    # +sizes+, the size of sprite piece a game names for each of its consoles, by console
    # (`sprite_piece_size: { gbc: [8, 16] }`), with each console held as its Symbol, when every
    # console draws pieces that size (Kit#refuse_unusable_sprite_piece_size!).
    def self.refuse_unusable_sprite_piece_sizes!(sizes)
      unless sizes.is_a?(Hash)
        raise ArgumentError, "sprite_piece_size: #{sizes.inspect} does not say which console it is for. To fix this, " \
                             "name the console with the size, like `sprite_piece_size: { gbc: [8, 16] }`."
      end

      sizes.to_h { |console, size| [named(console), self.for(console).refuse_unusable_sprite_piece_size!(size)] }
    end

    # What a game can tell about the console named +name+.
    def self.described(name, variant: nil) = self.for(name).described_as(variant)

    # The console +name+ names, as the Symbol every part of the library holds it as, so a console
    # named in a String is the same console and never a name compared and missed. A name no
    # console has is refused.
    def self.named(name) = self.for(name).name
  end
end
