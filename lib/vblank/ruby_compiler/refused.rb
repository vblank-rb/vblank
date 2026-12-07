# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The one compiler error: per-frame code that the console cannot run. Its message has three
    # lines. The first names the file and line, the construct, and says it cannot run on the
    # console. The second says why, in one sentence about the console. The third says what to do,
    # and starts "To fix this".
    #
    # A constant outside the subset is the one exception: it keeps the words today's front end
    # gives it, with its `allow:` way out (Constants).
    class Refused < BuildError
      # Say where this refusal was reached from: +place+ ("game.rb:42") is the line of a call, the innermost call first.
      # The words then end with the lines that called the method it is in, so a person can find the line of the game that
      # made the call, not only the line of the method that is refused.
      def reached_from(place)
        (@reached_from ||= []) << place
        self
      end

      # How many calls #reached_from has named.
      def calls_named = @reached_from&.length || 0

      def message
        return super if @reached_from.nil?

        "#{super}\nCalled from #{@reached_from.join(', from ')}."
      end

      # The error for +what+ (a phrase, with code in backticks) at +place+ ("game.rb:42").
      def self.at(place, what, why:, fix:) = new("#{place}: #{what} cannot run on the console.\n#{why}\n#{fix}")

      # Part of Ruby the compiler does not build yet, though the design says it will.
      def self.not_built_yet(place, what)
        new("#{place}: #{what} cannot run on the console yet.\n" \
            "The plain Ruby compiler builds only part of Ruby so far, and this is not in that part.\n" \
            "To fix this, build the game with `plain_ruby: :rewritten` on `VBlank.game`.")
      end

      # An object of the class +kind+, met at +place+, which answers `equal?` in its own way. The compiler tells objects
      # apart by which object each is, and Ruby's own `==` and `!=` do too, whatever `equal?` says.
      def self.own_identity!(kind, place)
        raise at(place, "#{Kinds::Variable.kind_words(kind).sub(/\Aa/, 'A')}, which has its own `equal?`,",
                 why: "The console tells two objects apart by which object each is, and a method of the game cannot change that.",
                 fix: "To fix this, give the method another name, such as `same_as?`.")
      end

      # The one error for +errors+, those that stopped lines of one build, each named once: the error itself where it
      # is the only one, so a build with one refused line reads as it did. Several are listed in the order of their
      # files and lines, after a line that counts them; one whose words name no line comes last.
      def self.listing(errors)
        return errors.first if errors.one?

        placed, unplaced = errors.partition { |error| error.message.match?(PLACE) }
        ordered = placed.each_with_index.sort_by do |error, met|
          _, file, line = error.message.match(PLACE).to_a
          [file, line.to_i, met]
        end
        Several.new("#{errors.size} lines of game code cannot run on the console. Each line is below.\n\n" \
                    "#{(ordered.map(&:first) + unplaced).map(&:message).join("\n\n")}", errors)
      end

      # The file and line a refusal's words start with.
      PLACE = /\A(.+?):(\d+): /

      # Several lines of one build refused, listed in one error (Refused.listing). +errors+ are the errors of each.
      class Several < Refused
        attr_reader :errors

        def initialize(message, errors)
          super(message)
          @errors = errors.freeze
        end
      end

      # A line refused only because it reads a local that a line left out before it sets (Exits#refuse_local_left_out!).
      # Once that line is named, this one is not: it can run where that line can.
      class LeftOut < Refused; end

      # A method that calls itself, or calls too deep. A walk that takes back what another refusal stopped, and walks it
      # another way, lets this one through: tried twice at every depth, it would never end.
      class TooDeep < Refused; end
    end

    # The walk met a stop on the path it is walking (PerFrameVerbs#stop_here!): nothing after it on
    # that path runs, so the walk leaves the path for the nearest place a path of the game's own
    # ends, a side of a played test or a round of a played loop, or the block. An Exception outside
    # StandardError, so nothing between rescues it by mistake.
    class Stopped < Exception # rubocop:disable Lint/InheritException -- a signal of the compiler's own
    end
  end
end
