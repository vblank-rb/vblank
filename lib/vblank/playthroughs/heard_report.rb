# frozen_string_literal: true

module VBlank
  module Playthroughs
    # The words of a HeardComparison that found the two cartridges unlike, for a person: what a failed
    # Testing::HeardAlike#assert_heard_alike says, and what `vblank compare --sound` prints.
    module HeardReport
      # A line for each difference, saying where the sound first differs and how
      # (Diagnostics::SoundMatch's words), a speaker's or a voice's own named; first the voices
      # chosen and how far the second was lined up, where either was; then, where each voice was
      # played alone, which voices differ and how.
      def self.difference_message(compared)
        lines = compared.differences.reject(&:voice).map do |difference|
          alone = "On the #{difference.speaker} speaker alone: " if difference.speaker
          "#{alone}#{measure_words(difference.found)}"
        end
        (hearing_lines(compared.hearing) + lag_lines(compared) + lines + voice_lines(compared.voices)).join("\n")
      end

      # How far after the first the second cartridge's sound starts, where it starts later or
      # earlier than a millisecond: every comparison is made after the two are lined up. Public for
      # `vblank compare --sound`, which says it of two that sound alike too.
      def self.lag_lines(compared)
        lag = compared.mixed.lag_seconds
        return [] if lag.abs < 0.001

        ["The second cartridge's sound starts #{format('%.0f', lag.abs * 1000)} ms #{lag.positive? ? 'after' : 'before'} " \
         "the first's, and the two were lined up before they were compared."]
      end

      # The voices the game chose to hear on each side (`hearing:`), first: every measure is of them.
      def self.hearing_lines(hearing)
        return [] if hearing.nil?

        first, second = hearing.map { |voices| voice_list_words(voices) }
        ["Heard alone: #{first} on the first cartridge and #{second} on the second."]
      end

      def self.voice_list_words(voices)
        return "the sound effects, on the voices they held" if voices == HeardComparison::SOUND_EFFECTS

        *most, last = voices
        "the #{most.empty? ? last : "#{most.join(', ')} and #{last}"} #{voices.size == 1 ? 'voice' : 'voices'}"
      end

      # Each voice that differs played alone, by name, and the voices alike.
      def self.voice_lines(voices)
        return [] if voices.nil?
        return ["No voice can be played alone on this console's emulator, so the voice that differs is not named."] if voices.empty?

        # A voice neither cartridge sounds is alike, though a comparison of nothing finds nothing heard.
        differing, alike = voices.partition { |_, compared| differs_when_heard?(compared) }
        if differing.empty?
          return ["Played a voice at a time, every voice is alike: the difference is in how they sound together."]
        end

        differing.map { |voice, compared| "Played alone, the #{voice} voice differs:\n  #{difference_message(compared).gsub("\n", "\n  ")}" } +
          (alike.empty? ? [] : ["Played alone, these voices are alike: #{alike.map(&:first).join(', ')}."])
      end

      def self.differs_when_heard?(compared)
        compared.differences.any? { |difference| difference.found.kind != :never_heard }
      end

      def self.measure_words(found)
        return "Neither cartridge is heard, so there is nothing to compare." if found.kind == :never_heard

        "At #{format('%.3f', found.at)} s #{Diagnostics::SoundMatch.describe(found)}."
      end
      private_class_method :hearing_lines, :voice_list_words, :voice_lines, :differs_when_heard?, :measure_words
    end
  end
end
