# frozen_string_literal: true

module VBlank
  module Cartridge
    # The library's own settings that hold for a while, on one thread or one Ractor, and change
    # what a read of a game gives or what is heard of it. While one is in force, no read is taken
    # from another Ractor or kept for one (Game#checked_program, Game#program), so a read answers as
    # this thread is set. Under one that changes what a read gives, an earlier read of this Ractor's
    # own does not answer either.
    #
    # A new setting of either kind joins this list, asked through a public method of its owner.
    # test_read_overrides.rb fails on a new key kept on a thread or a Ractor until the key is
    # listed there, as one kind or the other.
    module ReadOverrides
      # Whether a read here can differ from another Ractor's, or tell more or less of itself.
      def self.in_force?
        result_changed? ||
          VBlank.logger_given? ||                    # what the build logs is to be heard
          RubyCompiler::SetupNotice.interval_given? || # its notices come at other times
          !Messages::BuildStats.current.nil?         # an open record keeps each reading
      end

      # Whether what a read gives can differ here from what it gave before.
      def self.result_changed?
        Console::Answers.refusals_lifted? ||            # a check goes quiet
          Graphics::Image.adapter_given? ||             # pictures are read another way
          !RubyCompiler.keeping_calls? ||               # a call is refused instead of worked out
          Original::PackCache.default_folder_given? ||  # packs are kept elsewhere
          RubyCompiler::KnownSeed.given? ||             # the build starts from another seed
          Original.copies_hidden? ||                    # no copy of an original is there
          Original::FilesRead.recording? ||             # the files read are to be noted
          effect_bound_passed_over?                     # a bound is not checked
      end

      # Nothing can pass a bound over before the Super Nintendo's build is loaded, and asking must
      # not load it: a Ractor cannot (IR::Backends).
      def self.effect_bound_passed_over?
        !IR::Autoloads.pending?(IR::Backends, :SNES) && IR::Backends::SNES::EffectWakeCost.passed_over?
      end
      private_class_method :effect_bound_passed_over?
    end
  end
end
