# frozen_string_literal: true

module RubyDOSEmulator
  # Windows, where ctime is when a file was made, and a file that is open or loaded cannot be deleted. Read
  # once as the gem loads: a Ractor other than the main one cannot ask Gem.win_platform?.
  ON_WINDOWS = Gem.win_platform?
end
