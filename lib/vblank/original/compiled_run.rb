# frozen_string_literal: true

module VBlank
  module Original
    class WholeGameCheck
      # A game built as C already, played as Native::HeadlessRun plays one it builds itself.
      class CompiledRun < IR::Backends::Native::HeadlessRun
        def initialize(exe)
          super()
          @exe = exe
        end

        private

        def headless_program(_program) = @exe
      end
      private_constant :CompiledRun
    end
  end
end
