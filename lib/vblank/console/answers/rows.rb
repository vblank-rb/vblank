# frozen_string_literal: true

module VBlank
  module Console
    module Answers
      # One console's answer for one verb, for a reader of all of them at once (a docs site).
      # +console+ is the console's name, +group+ the reference page that tells the verb,
      # +shown+ :yes, :partly or :no, +proved+ whether a case in
      # test/all/vblank/console/answers/ proves the verb and each of its limits, +words+ what
      # the console says of it, +because+ why a :no is refused (REASONS), +source+ the document
      # that says so for :hardware, and +limits+ the Limits that make a :partly.
      #
      # +proved+ covers the verdict only: a small game shows what a build does, never why. A
      # :not_made +because+ is proved with it, and a :hardware one rests on its +source+.
      Row = Data.define(:console, :group, :verb, :shown, :proved, :words, :because, :source, :limits)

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
        Row.new(console: kit.name, group: group, verb: verb, shown: answer.shown,
                proved: !VERBS_WITHOUT_CASE.include?(verb),
                words: [answer.words, answer.page_note].compact.join(" "), because: answer.because, source: answer.source,
                limits: answer.shortfalls)
      end
      private_class_method :row
    end
  end
end
