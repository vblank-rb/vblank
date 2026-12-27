# frozen_string_literal: true

module VBlank
  module Diagnostics
    # How ffmpeg is asked for an MP4, for everything here that makes one: a film's (Film) and a
    # recording's (Live::RecordingVideo). Both make it in two steps. The pictures are piped to
    # ffmpeg as raw pixels while the game plays, into a file with pictures alone, and the sound is
    # written to a file of its own. Then ffmpeg puts the two in one file, copying the pictures as
    # they are. Both are command lines, a word an element.
    module VideoEncoding
      # ffmpeg reading frames of +width+ by +height+ in +pixel_format+ from its input, +rate+ of
      # them a second (a Rational keeps its two numbers), into +out+ as H.264. +output+ is what
      # else is asked of the file.
      def self.picture_pipe(ffmpeg, pixel_format:, width:, height:, rate:, out:, output: [])
        [ffmpeg, "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", pixel_format, "-s", "#{width}x#{height}",
         "-r", rate.to_s, "-i", "-", *output, "-pix_fmt", "yuv420p", "-c:v", "libx264", out]
      end

      # ffmpeg putting the pictures of +pictures+ and the sound of +sound+ into +out+, the sound as
      # AAC. +picture_input+ and +sound_input+ give how each file is read.
      def self.join(ffmpeg, pictures:, sound:, out:, picture_input: [], sound_input: [])
        [ffmpeg, "-y", "-loglevel", "error", *picture_input, "-i", pictures, *sound_input, "-i", sound,
         "-map", "0:v", "-map", "1:a", "-c:v", "copy", "-c:a", "aac", "-b:a", "192k", out]
      end
    end
  end
end
