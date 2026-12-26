# frozen_string_literal: true

module VBlank
  module Testing
    # One game's cartridge for one console, played with the presses of a play and compared with the
    # model on every pass (the console's checked run). Testing::ConsolePlay says what a test sees.
    class CartridgeRun
      # How many frames each pass took, +took+ a count a pass from the first, and +setting_up+ the
      # frames before the first pass was shown, as the model is told them. A pass left out of +took+
      # takes one frame.
      PassPace = Data.define(:took, :setting_up) do
        def self.kept_up = new(took: [], setting_up: 0)

        def frames_for(pass) = took.fetch(pass - 1, 1)

        # The pace of the first +passes+ passes, so that two can be compared.
        def up_to(passes) = with(took: (1..passes).map { |pass| frames_for(pass) })
      end

      # What the cartridge did. +pace+ is how long its passes took. +difference+ is how it differs
      # from the model in words, and +stopped+ what it stopped at, each nil for none, with +pass+
      # the one it starts in. +other_buttons+ is [pass, told, held] for a pass that got other
      # buttons than the play gave it. +cannot_answer+ is why the check cannot be made, nil where
      # it can. +timing_changes_play+ is whether the play comes out another way at one frame a pass
      # than at the cartridge's pace. +state+ is the game as the cartridge ended it, +save+ its save
      # memory and +screen+ its last picture.
      Outcome = Data.define(:pace, :difference, :stopped, :pass, :other_buttons, :cannot_answer,
                            :timing_changes_play, :state, :save, :screen)

      # A checked run that keeps each cartridge built once a Ractor, whatever number of plays and
      # tests use it, and keeps where its difference from the model was found.
      module NotesDifference
        attr_reader :difference, :differing_pass, :timing_changes_play

        # Whether the cartridge played to its end, so that what stops now is the model played again.
        def model_replayed? = @model_replayed

        def build(program)
          built = (Ractor.current[:vblank_console_cartridges] ||= {}.compare_by_identity)
          @built_for = program
          @rom = (built[program] ||= {})[self.class] ||= super
        end

        private

        # The model is played at the cartridge's pace to be compared with it. Where a pass took more
        # than a frame, it is played at one frame a pass as well: where the two are the same,
        # nothing the game does here depends on how long its passes take.
        def play_on_interpreter(program, frames, width, height, save)
          @model_replayed = true
          @timing_changes_play = false
          took = @frames_took
          setting_up = @setting_up
          return super if took.each_value.all?(1) && setting_up_counted.zero?

          @frames_took = {}
          @setting_up = nil
          kept_up = super(program, frames, width, height, save.dup)
          @frames_took = took
          @setting_up = setting_up
          paced = super
          unseen = uncompared_for_timing(program)
          @timing_changes_play = !self.class.first_difference(kept_up, paced, uncompared: unseen).nil?
          paced
        end

        # The frame counts differ whenever a pass takes longer. In a game that never reads them they
        # change nothing it does, nor anything a test reads.
        def uncompared_for_timing(program)
          return @uncompared if IR::Frames.reads_frame_clock?(program)

          @uncompared | [IR::Frames::COUNT, IR::Frames::SEEN, IR::Frames::STEP]
        end

        def moments_difference(interpreted)
          super.tap do |found|
            next unless found

            @difference = found
            @differing_pass = first_differing_pass(interpreted)
          end
        end

        def further_difference(program, before) = super.tap { |found| @difference ||= found }

        def first_differing_pass(interpreted)
          count = [interpreted.size, moments.size].min
          at = (0...count).find do |place|
            self.class.first_difference([interpreted[place]], [moments[place]], uncompared: @uncompared)
          end
          (at || count) + 1
        end
      end

      # Why the console's build does not make the game, once #build has found that it does not.
      attr_reader :unbuilt_reason

      # +player_class+ is the console's checked player, +program+ the game built as that console, and
      # +save+ the save memory the cartridge powers on with, nil for a new one.
      def initialize(player_class, program, save)
        @player_class = player_class
        @program = program
        @save = save || IR::SaveImage.new
      end

      # The cartridge built, or nil where the console's build does not make the game.
      def build
        BuildChecks.refuse_unmade!(@program)
        new_player.build(@program)
      rescue IR::Backends::NotMadeYet => e
        unbuilt("#{Console.described(@program.console).title} build does not make yet: #{e.part}")
      rescue Minitest::Skip => e
        unbuilt(e.message)
      end

      # The cartridge played from power-on with +presses+, the buttons of each pass after the first.
      def play(presses)
        return @outcome if presses == @presses

        @presses = presses
        @outcome = outcome_of(new_player.input_each_pass(presses))
      end

      private

      def unbuilt(reason)
        @unbuilt_reason = reason
        nil
      end

      # A player holding a copy of the save, so that every try powers on the same.
      def new_player = @player_class.new(save: @save.dup).extend(NotesDifference)

      def outcome_of(player)
        cannot_answer = stopped = difference = nil
        begin
          player.run(@program, frames: @presses.size)
        rescue Minitest::Skip => e
          # A question the run cannot answer is a skip of the suite's runs. A cartridge that stopped
          # is a fault of the game on this console, and no skip.
          if e.cause.is_a?(IR::Backends::RunComparison::CartridgeStopped)
            stopped = e.cause.message
          else
            cannot_answer = e.message
          end
        rescue IR::ProgramError => e
          if player.model_replayed?
            difference = "the model stopped, and the cartridge went on: #{e.message}"
          else
            stopped = e.message
          end
        rescue IR::Backends::RunComparison::StuckPass => e
          stopped = e.message
        rescue Minitest::Assertion => e
          difference = e.message
        end
        outcome(player, cannot_answer: cannot_answer, stopped: stopped, difference: player.difference || difference)
      end

      def outcome(player, cannot_answer:, stopped:, difference:)
        played_out = !(cannot_answer || stopped || difference)
        Outcome.new(pace: pace_taken(player), difference: difference, stopped: stopped,
                    pass: stopped ? player.last_pass_found + 1 : player.differing_pass,
                    other_buttons: player.pass_with_other_buttons(@presses.size + 1), cannot_answer: cannot_answer,
                    timing_changes_play: player.timing_changes_play, state: (player.game_state if played_out),
                    save: player.save, screen: player.screen)
      end

      # The frames each pass took on +player+'s cartridge. Frames spent setting up move only the
      # count of frames since power-on, so they are read for a game that reads that count.
      def pace_taken(player)
        setting_up = IR::Frames.counts_from_power_on?(@program) ? player.setting_up_counted : 0
        PassPace.new(took: (1..@presses.size).map { |pass| player.frames_took(pass) }, setting_up: setting_up)
      end
    end
  end
end
