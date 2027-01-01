# frozen_string_literal: true

module VBlank
  module IR
    # Can the lines that read a method's answer after its calls read the variable that the one
    # routine of its copies sets, so that no call copies it? The standard name is copy coalescing.
    #
    # Every copy of a method answers in a variable of its own. Made one routine they all set one
    # variable, and the next call of the routine sets it again. So a line may read it there only
    # where no call can have run since the call whose answer it wants: in the lines that follow
    # that call, up to the first that can call a routine or wait, and in the test of an `if` there.
    # A read anywhere else, or a line of the caller that sets the variable, keeps the copies.
    class CopyCoalescing
      # Lines that wait for a frame, or that never end.
      WAITING_OR_ENDLESS_KINDS = %i[wait_vblank loop halt].freeze

      def initialize(program, calls)
        @program = program
        @calls = calls
      end

      # For +answers+, each a routine and the variable of its own that it answers in: the reads of
      # those variables after the routines' calls, as one list for all, or nil where any one of
      # them is read or set anywhere else.
      def reads_after_calls(answers)
        mentions = mentions_of(answers.map(&:last).to_set)
        answers.flat_map do |routine, variable|
          reads = @calls.fetch(routine, []).flat_map { |call| reads_after(call, variable) }
          elsewhere = mentions.fetch(variable, []).filter_map { |node, owner| node unless owner == routine }
          return nil unless same_nodes?(reads, elsewhere)

          reads
        end
      end

      # Must be told of every line added to the program, so that the next question sees it.
      def index_added_lines(lines)
        lines.each { |line| index_names(line, under: top_node_of(line)) } if @top_nodes_by_name
      end

      private

      # Each node of the program that names one of +variables+, with the routine it is in. Only the
      # routines and lines that the index has for those names are walked, and only those still in
      # the program.
      def mentions_of(variables)
        indexed = Set.new.compare_by_identity.merge(variables.flat_map { |name| top_nodes_by_name.fetch(name, []).to_a })
        in_program = Set.new.compare_by_identity.merge(@program.children)
        indexed.select { |top| in_program.include?(top) }.each_with_object({}) do |top, found|
          owner = top.kind == :func ? top.name : nil
          top.walk do |node|
            UnneededCopies.names_in(node).each { |name| (found[name] ||= []) << [node, owner] if variables.include?(name) }
          end
        end
      end

      # For each name, the routines and lines at the top of the program that name it. Made at the
      # first question. A name that one of them holds no more costs only the walk of it.
      def top_nodes_by_name
        return @top_nodes_by_name if @top_nodes_by_name

        @top_nodes_by_name = {}
        @program.children.each { |top| index_names(top, under: top) }
        @top_nodes_by_name
      end

      def index_names(line, under:)
        line.walk.flat_map { |node| UnneededCopies.names_in(node) }.uniq.each do |name|
          (@top_nodes_by_name[name] ||= Set.new.compare_by_identity) << under
        end
      end

      def top_node_of(line)
        line = line.parent until line.parent.equal?(@program)
        line
      end

      def reads_after(call, variable)
        lines = call.parent.children
        following = lines.drop(lines.index { |line| line.equal?(call) } + 1)
        quiet = following.take_while { |line| quiet?(line) }
        test = following[quiet.size]
        (quiet + (test&.kind == :if ? [test.cond] : [])).flat_map { |line| reads_in(line, variable) }
      end

      def quiet?(line) = line.walk.all? { |node| node.callees.empty? && !WAITING_OR_ENDLESS_KINDS.include?(node.kind) }

      def reads_in(line, variable) = line.walk.select { |node| node.kind == :var_ref && node.name == variable }

      # Are the two lists the same nodes, each as often? A node held in two places is in both twice.
      def same_nodes?(reads, mentions)
        reads.size == mentions.size && counted(reads) == counted(mentions)
      end

      def counted(nodes) = nodes.each_with_object({}.compare_by_identity) { |node, count| count[node] = count.fetch(node, 0) + 1 }
    end
  end
end
