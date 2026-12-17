#!/usr/bin/env ruby
# frozen_string_literal: true

# Plays AdLib logs through VBlank's model of the chip and through DOSBox's, and says where the two
# sound different (Diagnostics::AdLibComparison says what is compared and how).
#
#   bundle exec ruby tools/adlib_compare.rb [--seconds 20] [--ticks 700] [--skip-header] FILE.imf...
#
# A file is an AdLib log of four bytes a write (the register, the value, and a wait of two bytes,
# low byte first). Wolfenstein 3D's tracks carry their length in two bytes first, which
# --skip-header takes off. Each file gets a report line: windows compared, the scales' ratio, then
# the median, 95th percentile and worst of each measure.

require "vblank"
require "vblank/diagnostics"

$stdout.sync = true

seconds = 20
ticks = 700
skip_header = false
files = []
args = ARGV.dup
until args.empty?
  case (arg = args.shift)
  when "--seconds" then seconds = Integer(args.shift)
  when "--ticks" then ticks = Integer(args.shift)
  when "--skip-header" then skip_header = true
  else files << arg
  end
end
abort "usage: adlib_compare.rb [--seconds N] [--ticks N] [--skip-header] FILE.imf..." if files.empty?

def stat(value, digits = 1) = value.nil? ? "-" : value.round(digits).to_s

puts "track                 windows unmatched gain dB | loudness dB med/p95/max | pitch cents med/p95/max (other notes) | spectrum dB med/p95/max | onset ms med/p95/max (keys)"
files.each do |file|
  bytes = File.binread(file)
  bytes = bytes.byteslice(2..) if skip_header
  writes = VBlank::Audio::OPL2Log.from_imf(bytes.byteslice(0, bytes.bytesize - (bytes.bytesize % 4)), ticks_per_second: ticks).writes
  report = VBlank::Diagnostics::AdLibComparison.new(writes: writes, ticks_per_second: ticks, seconds: seconds, name: File.basename(file)).report
  line = format("%-21s %7d %9d %7s | %s/%s/%s | %s/%s/%s (%d) | %s/%s/%s | %s/%s/%s (%d)",
                report.name, report.windows, report.unmatched, stat(report.gain_db),
                stat(report.loudness.median), stat(report.loudness.p95), stat(report.loudness.worst),
                stat(report.pitch.median), stat(report.pitch.p95), stat(report.pitch.worst), report.different_note,
                stat(report.spectrum.median), stat(report.spectrum.p95), stat(report.spectrum.worst),
                stat(report.onsets.median), stat(report.onsets.p95), stat(report.onsets.worst), report.onsets.count)
  puts line
  report.worst_windows.each do |window|
    puts format("    worst spectrum at %.2f s: %.1f dB (loudness %+.1f dB, pitch %+.1f cents)", window.seconds, window.spectrum_db, window.loudness_db, window.pitch_cents)
  end
end
