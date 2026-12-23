# frozen_string_literal: true

require "did_you_mean"

module VBlank
  module Diagnostics
    # A mistake in a project's own Ruby, a film file or film_settings.rb, as `vblank film` tells it:
    # the file and the line in the project, and what is wrong there, in place of Ruby's backtrace.
    #
    #   films/typo.rb line 2: nothing here is called `prats`. Did you mean `parts`? ...
    class FilmFileError < Messages::SourceError
      # Run the block, which runs code of the files +paths+ (full paths), and turn an error that
      # Ruby raised in one of them into a FilmFileError naming the file and the line. A build's own
      # error is told as the build tells it, and an error raised outside those files stays as it is.
      def self.naming_file_and_line(paths)
        yield
      rescue VBlank::BuildError, Film::MissingTool, Emulator::Missing, FilmFileError
        raise
      rescue SyntaxError => e
        raise unless paths.include?(e.path)

        raise from_syntax_error(e, hint: braces_hint(e.path, syntax_error_line(e)))
      rescue StandardError, ScriptError => e
        at = e.backtrace_locations&.find { |location| paths.include?(location.path) } or raise
        raise new(at.path, at.lineno, problem_in(e))
      end

      # `side "ours" { ... }` is not Ruby: the braces go with the string. It is how a side with a
      # block is often written, so it is told how to write it.
      def self.braces_hint(path, line)
        label = File.readlines(path)[line - 1].to_s[/\bside\s+("[^"]*"|'[^']*'|:\w+)\s*\{/, 1] or return ""

        "\nTo give `side` a block in braces, put the label in parentheses: side(#{label}) { ... }"
      end

      def self.problem_in(error)
        receiver = receiver_of(error)
        return unknown_word(error.name.to_s, receiver.class) if receiver.is_a?(FilmScript) || receiver.is_a?(FilmSettings)
        return error.message if error.instance_of?(ArgumentError)

        "#{error.message.gsub(/VBlank::Diagnostics::(FilmScript|FilmSettings)::/, '')} (#{error.class})"
      end

      # The object a NameError's name was asked of, or nil for another error, and for a NameError
      # that has none.
      def self.receiver_of(error)
        error.receiver if error.is_a?(NameError)
      rescue ArgumentError
        nil
      end

      # +name+ written in a film file or a settings file, where +words+ (FilmScript or
      # FilmSettings) has nothing of that name.
      def self.unknown_word(name, words)
        meant = DidYouMean::SpellChecker.new(dictionary: words::WORDS).correct(name).first
        "nothing here is called `#{name}`.#{" Did you mean `#{meant}`?" if meant} The words of " \
          "#{words::KIND} are #{words::WORDS[0...-1].join(', ')} and #{words::WORDS.last}."
      end
      private_class_method :braces_hint, :problem_in, :receiver_of, :unknown_word
    end
  end
end
