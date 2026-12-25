# frozen_string_literal: true

module VBlank
  module Testing
    # What a test's player is on the native lowering's run: the game played as C and checked
    # against the interpreter on every frame (Computer::Check says what it compares).
    class CheckedPlayer < IR::Backends::Native::CheckedRun
      include DisagreementFailsTest
      include PlaysRunConsole
      include UnpackingPlayedToItsEnd
    end
  end
end
