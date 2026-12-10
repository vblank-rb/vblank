# frozen_string_literal: true

# Brings in the unpacking part as today's front end reads it. A file names no front end, so the one
# VBLANK_PLAIN_RUBY names reads it, and it is the rewrite here whatever the default is.
named = ENV.fetch("VBLANK_PLAIN_RUBY", nil)
ENV["VBLANK_PLAIN_RUBY"] = "rewritten"
begin
  VBlank.require_game_file "handed_unpacking_part"
ensure
  ENV["VBLANK_PLAIN_RUBY"] = named
end
