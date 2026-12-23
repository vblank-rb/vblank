# frozen_string_literal: true

module VBlank
  module Messages
    # A number of bytes in a person's words: plain bytes under 1KB, whole or one-decimal KB above,
    # so tiny amounts do not all read "0KB".
    module SizeWords
      module_function

      def human_size(bytes)
        return "#{bytes}B" if bytes < 1024

        kb = bytes / 1024.0
        kb == kb.round ? "#{kb.round}KB" : "#{format('%.1f', kb)}KB"
      end
    end
  end
end
