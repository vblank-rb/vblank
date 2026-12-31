# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The most places of a room of many slots (ObjectRoom) that can be taken at once, where the
    # program proves one. A room that holds as many is never full, so the build does not warn that
    # the game can stop there.
    #
    # When a line makes an object, a place that is taken was held as the pass began, or was made in
    # this pass before that line. A place let go of in the pass was one or the other, so it is
    # counted while it stays taken. As the pass began, only what outlasts a pass held a place. Where
    # each such holder is an Array that the game gave a capacity, there were no more of them than
    # those capacities come to. So the most at once is that sum and the most that one pass makes.
    #
    # Any other holder (a variable, a field, an Array made as the game plays or with a capacity
    # that VBlank chose) and any line that makes one a number of times that is not written in the
    # program leaves the most unknown, and the warning stays.
    class RoomBound
      Reach = IR::Reach

      # Statements that run what they hold once at most, each time they run.
      ONCE_AT_MOST = %i[every after inside else].freeze

      # What a line makes in a pass is not known: thrown to #count_most from however deep it is met.
      NOT_KNOWN = :room_bound_not_known

      # +program+ is the whole game, and +arrays+ the rooms of the Arrays that setup made.
      def initialize(program, arrays)
        @program = program
        @arrays = arrays.select { |array| array.instance_of?(ObjectArrayRoom) }
        @routines = program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
      end

      # The most places of +room+ taken at once, or nil where it is not known.
      def count_most(room)
        held = count_held(room) or return nil

        catch(NOT_KNOWN) { held + count_made_in_pass(room) }
      end

      private

      # What the capacities of the Arrays that hold objects of +room+ come to, or nil where one of
      # its holders is anything else.
      def count_held(room)
        holding = @arrays.select { |array| array.object_room.equal?(room) }
        return nil if holding.any?(&:guessed?)

        names = holding.flat_map(&:list_names)
        holding.sum(&:capacity) if room.held_only_by? { |name| names.include?(name) }
      end

      # How many objects of +room+ one pass of the game loop makes at most. Each line that makes one
      # has a stop beside it for a full room, so the stops are what is counted.
      def count_made_in_pass(room)
        loops = @program.walk.select { |node| node.kind == :loop }
        throw NOT_KNOWN unless loops.one?

        @room = room
        @game_loop = loops.first
        @counted = {}
        @counting = []
        # A line that runs with no pass of its own (setup, a timer's tick) is in no pass counted
        # here.
        outside = Reach.handlers(@program).sum { |handler| count_inside(handler) } + count_inside(@program)
        throw NOT_KNOWN if outside.positive?

        count_inside(@game_loop).tap { throw NOT_KNOWN if count_made_in_unmet_routines.positive? }
      end

      # The objects that the routines the game loop was not seen to call make, themselves or through
      # what they call. What runs one (each frame, for a `once_a_frame`) was not counted.
      def count_made_in_unmet_routines = (@routines.keys - @counted.keys).sum { |name| count_made_by(name) }

      # The objects made each time +node+ runs, at most.
      def count_made(node)
        case node.kind
        when :func then 0 # Its lines run where it is called.
        when :stop then @room.full_stop_message?(node.message) ? 1 : 0
        when :if then [node.children.sum { |line| count_made(line) }, node.else ? count_inside(node.else) : 0].max
        when :repeat then count_made_in_rounds(node)
        when :call, :call_one_of, :case then count_made_by_one_of(Reach.routines_named([node]))
        when *ONCE_AT_MOST then count_inside(node)
        else
          return 0 if node.equal?(@game_loop) || count_inside(node).zero?

          throw NOT_KNOWN
        end
      end

      def count_inside(node) = (node.children + node.operand_nodes).uniq(&:__id__).sum { |each| count_made(each) }

      # A loop makes what one round does, as many times as the number written for it.
      def count_made_in_rounds(node)
        each_round = count_inside(node)
        return 0 if each_round.zero?

        throw NOT_KNOWN unless node.count.kind == :int

        each_round * [node.count.value, 0].max
      end

      # What the one of the routines +names+ that makes the most does. A call by a name that nothing
      # is known of yet has none.
      def count_made_by_one_of(names)
        throw NOT_KNOWN if names.empty?

        names.map { |name| count_made_by(name) }.max
      end

      # The objects the routine named +name+ makes each time it is called.
      def count_made_by(name)
        @counted[name] ||= begin
          routine = @routines[name]
          throw NOT_KNOWN if routine.nil? || @counting.include?(name)

          @counting.push(name)
          count_inside(routine).tap { @counting.pop }
        end
      end
    end
  end
end
