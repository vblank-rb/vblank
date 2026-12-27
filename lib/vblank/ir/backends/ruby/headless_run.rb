# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Ruby
        # A game run as Ruby with no window (runtime/rg_headless.rb, played by the Ruby running
        # this), driven and read back through the calls a test makes on Backends::Reference.
        #
        # The windowless Ruby program prints the lines the native lowering's windowless program
        # prints, so everything about reading it — the variables, the lists, the picture file,
        # the sprites — is Computer::HeadlessRun's, and only the program it plays is this one's.
        class HeadlessRun < Computer::HeadlessRun
          # Raised for something a test asks that the Ruby lowering cannot answer yet. The shared
          # one's, since both are asked the same questions.
          CannotAnswer = Computer::HeadlessRun::CannotAnswer

          # Plays the game with YJIT, or without it, whatever this Ruby has. `vblank run` asks it of
          # a script or a tape: its own Ruby has YJIT set for a build, or none.
          def play_with_yjit(on)
            @yjit = on
            self
          end

          # Call the block with each crowd of sprites the console cannot draw, once each, in the
          # words a person playing is told. `vblank run` asks it of a script or a tape.
          def telling_crowded_rows(&told)
            @on_crowded_row = told
            self
          end

          private

          def crowd_options = @on_crowded_row ? ["--tell-crowded-rows"] : []

          def headless_program(program) = Ruby.new.build_headless(program, crowd_words: !@on_crowded_row.nil?)

          # The script is played by the Ruby running this, without RubyGems, which nothing in it
          # needs, and without the bundler settings a test run under `bundle exec` would hand on.
          #
          # YJIT is what makes a game played as Ruby several times faster. The Ruby that plays the
          # game is this one's child and inherits none of its settings, so it is told on its
          # command line: what #play_with_yjit was given, else YJIT when this Ruby has it.
          def program_command(script) = [PROGRAM_ENVIRONMENT, RUBY_PROGRAM, "--disable-gems", *jit_flags, script]

          def jit_flags
            return [] unless defined?(RubyVM::YJIT)

            (@yjit.nil? ? RubyVM::YJIT.enabled? : @yjit) ? ["--yjit"] : []
          end

          def lowering_name = "the Ruby lowering"
          def skip_helper_name = "skip_on_ruby"
        end
      end
    end
  end
end
