# frozen_string_literal: true

module VBlank
  module Testing
    # The same, on the Ruby lowering's run: the game played as Ruby (Ruby::CheckedRun), checked
    # against the interpreter on every frame by the same check. What its runtime cannot do yet is a
    # skip naming it, so the run's count of skips by reason says what is left to do.
    class RubyCheckedPlayer < IR::Backends::Ruby::CheckedRun
      include DisagreementFailsTest
      include PlaysRunConsole

      def run(program, max_steps: nil, frames: nil)
        super
      rescue IR::Backends::Ruby::RuntimeGap => e
        raise MissingFeature, gap_reason(e)
      end

      private

      def gap_reason(gap) = "Ruby's runtime does not have yet: #{gap.part}"
    end
  end
end
