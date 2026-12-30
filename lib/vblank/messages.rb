# frozen_string_literal: true

# How a build talks to the person running it, while it is still building — the English names
# for shared things, the progress line, where the printing goes, and which line of the author's
# own file to blame. None of it needs a cartridge to exist, which is what separates it from
# Diagnostics, the part that reads a finished or running one back.

require_relative "messages/made_names"     # Names the build makes up for what nobody wrote
require_relative "messages/plain_words"    # What a person calls a thing: the build's English
require_relative "messages/size_words"     # A number of bytes in a person's words
require_relative "messages/progress"       # What a build reports while it runs
require_relative "messages/phase_log"      # Each phase of a build and its time, told to the log
require_relative "messages/build_stats"    # The file a build leaves saying where its time went
require_relative "messages/build_output"   # Where a build prints
require_relative "messages/build_stopped"  # The first line of a build that stopped
require_relative "messages/source_error"   # A mistake in a person's own file, with its line
require_relative "messages/written_mistake" # The mark of a mistake no later reading can lift
require_relative "messages/shown_path"      # How a line is named in a file handed to other people
require_relative "messages/author_source"  # The first line outside the framework, to blame for a mistake
require_relative "messages/outside_program" # A program VBlank runs: found, asked its version, and how to get it
