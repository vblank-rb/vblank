# frozen_string_literal: true

module VBlank
  module Console
    module Answers
      # One console's answer for one verb, for a reader of all of them at once (a docs site).
      # +console+ is the console's name, +group+ the reference page that tells the verb,
      # +shown+ :yes, :partly or :no, +proved+ whether a case in
      # test/all/vblank/console/answers/ proves the verb and each of its limits, +words+ what
      # the console says of it, +because+ why a :no is refused (REASONS), +source+ the document
      # that says so for :hardware, +limits+ the Limits that make a :partly, and +parts+ a
      # PartAnswer for every part of the verb that any console answers on its own.
      #
      # ### A matrix of every console
      #
      # A verb's line is +shown+ of its row on each console, and each line under it is one of
      # +parts+: every console's row has the same parts in the same order, so nothing else is
      # needed to draw it. A part can be :no where its verb is :yes, because it needs a part the
      # console refuses (+needs+). Such a part is not one of +limits+.
      #
      # +proved+ covers the verdict only: a small game shows what a build does, never why. A
      # :not_made +because+ is proved with it, and a :hardware one rests on its +source+.
      Row = Data.define(:console, :group, :verb, :shown, :proved, :words, :because, :source, :limits, :parts)

      # One part of a verb on one console: +part+ the plain words for it, and +shown+ :yes or :no.
      # A :no has the +words+, +because+ and +source+ of what refuses it: the verb or the part's
      # own limit, or, where +needs+ names a Need, the part it needs.
      PartAnswer = Data.define(:key, :part, :shown, :words, :because, :source, :needs)

      # The part that a PartAnswer is :no because of.
      Need = Data.define(:verb, :key, :part)

      # The parts of +verb+ that any console's table answers on its own, and those that need
      # another part, in the order of PARTS.
      def self.part_keys(verb)
        limited = Console.kits.flat_map { |kit| kit.answers.answer(verb).limits.map(&:key) }
        needing = PART_NEEDS.keys.filter_map { |of, key| key if of == verb }
        PARTS.keys & (limited | needing)
      end

      # Every answer of every console, in a fixed order: the consoles as Console.kits has them,
      # and each console's verbs as GROUPS has them. It reads the tables alone and builds nothing.
      def self.rows
        Console.kits.flat_map do |kit|
          GROUPS.flat_map do |group, verbs|
            verbs.map { |verb| row(kit, group, verb) }
          end
        end
      end

      def self.row(kit, group, verb)
        answer = kit.answers.answer(verb)
        # A no is read alone, so it is given the reason itself and not the verb it points at.
        words = answer.refused? ? kit.answers.words_of(verb) : answer.words
        Row.new(console: kit.name, group: group, verb: verb, shown: answer.shown,
                proved: !VERBS_WITHOUT_CASE.include?(verb),
                words: [words, answer.page_note].compact.join(" "), because: answer.because, source: answer.source,
                limits: answer.shortfalls, parts: part_keys(verb).map { |key| kit.answers.part_answer(verb, key) })
      end
      private_class_method :row
    end
  end
end
