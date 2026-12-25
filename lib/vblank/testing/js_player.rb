# frozen_string_literal: true

module VBlank
  module Testing
    # The same, on the JavaScript lowering's run: the game played as JavaScript under node
    # (JS::CheckedRun), checked against the interpreter on every frame by the same check.
    class JSCheckedPlayer < IR::Backends::JS::CheckedRun
      include DisagreementFailsTest
      include PlaysRunConsole
    end
  end
end
