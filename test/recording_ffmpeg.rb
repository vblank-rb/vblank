# frozen_string_literal: true

# Records a call to ffmpeg and passes it on to the real one, for the film's tests on Windows,
# which cannot run the shell script they use elsewhere. A test runs it by path, from a batch
# file, and never requires it:
#
#   ruby recording_ffmpeg.rb LOG COPY FFMPEG ARGUMENTS...
#
# It records its arguments in LOG, copies its input to the file COPY as it arrives, and passes
# the input to the real ffmpeg, FFMPEG.

log, copy_path, real_ffmpeg, *arguments = ARGV
File.write(log, "ffmpeg #{arguments.join(' ')}\n", mode: "a")
$stdin.binmode
IO.popen([real_ffmpeg, *arguments], "wb") do |ffmpeg|
  File.open(copy_path, "wb") do |copy|
    # A test reads the copy while the film is still being made.
    copy.sync = true
    loop do
      chunk = $stdin.readpartial(65_536)
      copy.write(chunk)
      ffmpeg.write(chunk)
    end
  rescue EOFError
    nil # the whole input has arrived
  end
end
exit($?.exitstatus)
