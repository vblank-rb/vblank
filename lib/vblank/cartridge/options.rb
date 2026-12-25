# frozen_string_literal: true

module VBlank
  module Cartridge
    # The parts a build can leave out (Options#left_out)
    LEFT_OUT_PARTS = %i[sound].freeze

    # How a game is built, as one value: what a game sets for its cartridge beside its name.
    #
    # A game sets these where it is named (`VBlank.game "NAME", consoles: %i[gba], save_memory: 128`) or where it
    # is built (`VBlank.build`), and they are needed a long way from there — the frame pacing and
    # the save memory by the Builder running the game's block, the two speed settings by the
    # lowering. Passed as loose keywords they had to be written into every signature on the way
    # down, and a new one meant six edits; as one value a new setting is a field here, and every
    # step between the game and the place that reads it carries it without knowing it is there.
    #
    # Checked as it is made, so a setting that cannot be right is refused at the line that set
    # it, before anything is read off disk.
    #
    # +frame_sync+ is :auto (the framework paces each game_loop) or :manual (the game places
    # `wait_vblank` itself). +save_memory+ is how much save memory the cartridge has, in kilobytes
    # (8, 32, 64 or 128), or nil to let the game's save_data records decide. 8 is the EEPROM, which
    # only a game that asks for it gets (see IR::SaveLayout::EEPROM).
    # +console+ names the console the game is built for (see Console::Kit), held as its Symbol
    # however it was written. It is nil until something names one: a game names its consoles where it
    # is named and is built for one of them, and VBlank.build refuses a build that names none.
    #
    # +fast_cartridge+, +fast_code+ and +stack_room+ are settings only the Advance has, and only its
    # build reads them: what each means, what it is when nothing is set, and which values it can
    # take are Cartridge::AdvanceBuild's, and so is refusing a value it cannot use. Each is nil when
    # the game sets none, so that a build for another console can tell a setting it does not
    # have from one nobody asked for (see Console.refuse_unusable_console_settings!).
    #
    # +variant+ names the hardware this copy of the console has beyond the plain one (a chip on a
    # Super Nintendo cartridge, Console::Variant), or is nil for the plain console. It is checked
    # against the console's kit, so a variant the console does not have is refused here.
    #
    # +sprite_piece_size+ is the size each console draws a sprite's pieces at, by console
    # (`{ gbc: [8, 16] }`); a console it does not name draws them the size its kit gives first
    # (Console::Kit#sprite_piece_sizes). It is by console because each has sizes of its own, so one
    # game for two consoles can name a size for each. A size a console does not draw is refused here.
    #
    # +for_computer+ marks that the game is being built to play on a computer (as C, for a web page, or as
    # Ruby) rather than as a cartridge. It changes nothing by itself: the game asks with
    # `built_for_computer?` and picks its own default.
    #
    # +sound+ is how all of the game's sound is played (Cartridge::SoundSettings), given as a Hash
    # where the game is named and held as a SoundSettings.
    #
    # +players+ is how many players the game takes, by console (Cartridge::Players), held as
    # { key => Range }; empty where the game set none.
    #
    # +consoles+ is every console the game is for, as its `consoles:` names them, so a game can ask
    # `built_for?` about any of them and is told plainly when it asks about one it is not for. It is
    # nil for a build that names only +console+ (`VBlank.build`); see #game_consoles.
    #
    # +pack_at_start+ makes a build for a computer leave the game's data pack out: `data_pack` reads
    # no copy of the original, and the program reads the pack from a file it is handed as it starts
    # (Builder::DataPacks says how). A cartridge build refuses it there, since a cartridge holds its data.
    #
    # +features+ are the parts of the game a build can leave out, each to the features it brings, as
    # the game named them (Cartridge::Features). +features_built+ are the ones this build has, each
    # with what it brings, or nil for every one (Game#with_features).
    #
    # +starts+ are what this build starts variables and lists at in place of what the game declares,
    # by name (Game#starting_with), in order of name; empty for the game as declared.
    #
    # +left_out+ are the parts of the game this build leaves out altogether (LEFT_OUT_PARTS): `:sound`
    # builds every sound verb as nothing (Builder::SilentSound). It is the second axis of a build
    # beside +features_built+, which only keeps: no feature of the game can name what is left out
    # here. The slice `silent` sets it (Game#slice).
    Options = Data.define(:frame_sync, :fast_cartridge, :fast_code, :save_memory, :stack_room, :console,
                          :variant, :sprite_piece_size, :for_computer, :players, :consoles, :pack_at_start,
                          :features, :features_built, :starts, :left_out, :sound) do
      def initialize(frame_sync: :auto, fast_cartridge: nil, fast_code: nil, save_memory: nil, stack_room: nil,
                     console: nil, variant: nil, sprite_piece_size: {}, for_computer: false, players: nil,
                     consoles: nil, pack_at_start: false, features: {}, features_built: nil, starts: {}, left_out: [],
                     sound: nil)
        features = Features.refuse_unusable!(features)
        sound = SoundSettings.refuse_unusable!(sound)
        # In order of name, so starts given in any order are one build and one key in a build cache.
        starts = Ractor.make_shareable(starts.to_h { |name, value| [name.to_sym, value.dup] }.sort.to_h)
        features_built = Features.brought_by(features, features_built) unless features_built.nil?
        left_out = refuse_unknown_parts!(left_out)
        console = Console.named(console) unless console.nil?
        consoles = consoles&.map { |name| Console.named(name) }&.freeze
        sprite_piece_size = Console.refuse_unusable_sprite_piece_sizes!(sprite_piece_size).freeze
        players = Players.refuse_unusable!(players).freeze
        unless variant.nil?
          raise ArgumentError, "A variant needs a console. To fix this, name the console too." if console.nil?

          variant = Console.for(console).variant(variant)&.name
        end
        unless %i[auto manual].include?(frame_sync)
          raise ArgumentError, "frame_sync must be :auto or :manual, got #{frame_sync.inspect}"
        end
        unless save_memory.nil? || IR::SaveLayout::NAMEABLE.include?(save_memory)
          raise ArgumentError, "save_memory: #{save_memory.inspect} is not a size of save memory. A cartridge " \
                               "has 0.5 (512 bytes), 8, 32, 64 or 128 kilobytes. To fix this, use one of those numbers, or leave " \
                               "save_memory: out and the build picks the smallest that holds the saves."
        end

        super
      end

      # Whether this build leaves out the part +name+ (`:sound`).
      def left_out?(name) = left_out.include?(name)

      # +parts+ as a frozen list in a fixed order, so the same parts are one build and one cache key.
      private def refuse_unknown_parts!(parts)
        names = Array(parts).map(&:to_sym)
        unknown = names - LEFT_OUT_PARTS
        unless unknown.empty?
          raise ArgumentError, "A build cannot leave out :#{unknown.first}. It can leave out " \
                               "#{LEFT_OUT_PARTS.map { |part| ":#{part}" }.join(', ')}."
        end
        (LEFT_OUT_PARTS & names).freeze
      end

      # The consoles the game is for: the ones it names, or the one console this build names when it
      # was given no list.
      def game_consoles = consoles || [console].compact

      # Whether this build has the feature +name+, which the game declares.
      def feature_built?(name) = features_built.nil? || features_built.include?(name)
    end
  end
end
