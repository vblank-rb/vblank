# frozen_string_literal: true

module VBlank
  module Messages
    # A number of bytes in a person's words: plain bytes under 1KB, whole or one-decimal KB or MB
    # above, so tiny amounts do not all read "0KB".
    module SizeWords
      module_function

      # +bytes+ for a message about what does not fit: in the largest unit that reads as 1 or more
      # once rounded, to one decimal place and rounded up, so that a game made smaller by the
      # amount given fits.
      def size_in_words(bytes)
        return "#{bytes} #{bytes == 1 ? 'byte' : 'bytes'}" if bytes < 1024

        tenths = (bytes * 10).fdiv(1024).ceil
        unit = "KB"
        if tenths >= 10_240
          tenths = (bytes * 10).fdiv(1024 * 1024).ceil
          unit = "MB"
        end
        "#{(tenths % 10).zero? ? tenths / 10 : tenths / 10.0} #{unit}"
      end

      def human_size(bytes)
        return "#{bytes}B" if bytes < 1024

        kb = bytes / 1024.0
        kb == kb.round ? "#{kb.round}KB" : "#{format('%.1f', kb)}KB"
      end
    end
  end
end
