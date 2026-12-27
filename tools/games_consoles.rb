# frozen_string_literal: true

# Prints the consoles a game of games/ is for, as a line of JSON, for `rake games:check`
# (tools/games_record.rb).
#
#   ruby -I lib tools/games_consoles.rb <game.rb>

require "vblank"
require "json"
require "stringio"

real_stdout = $stdout
$stdout = StringIO.new
load File.expand_path(ARGV.fetch(0))
real_stdout.puts JSON.generate(VBlank.registered_games.last.consoles)
$stdout = real_stdout
