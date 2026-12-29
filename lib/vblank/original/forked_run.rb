# frozen_string_literal: true

module VBlank
  module Original
    # Runs a block in a child process made by fork, and answers what the block answered (Marshal
    # carries it back), or a Failed. What the block does to the process goes with the child: its
    # objects, its traces, its handlers.
    #
    # The child prints nothing and runs no `at_exit` handler. It is killed when it takes longer than
    # it is given, and when the parent leaves the call any other way (a Ctrl-C, an error), and it is
    # always waited for.
    class ForkedRun
      # Why the child gave no answer.
      Failed = Data.define(:reason)

      # The answer's size goes ahead of it, so half an answer is told from a whole one.
      SIZE_BYTES = 8
      READ_AT_ONCE = 65_536

      # Whether this process can fork here: not on Windows, and only from the main Ractor.
      def self.possible? = Process.respond_to?(:fork) && Ractor.main?

      def self.call(seconds:, &block) = new(seconds: seconds).call(&block)

      # +seconds+ is how long the child may take, by the clock.
      def initialize(seconds:)
        @seconds = seconds
      end

      def call(&block)
        # What is still in a buffer would be printed by both processes.
        $stdout.flush
        $stderr.flush
        reader, writer = IO.pipe
        [reader, writer].each(&:binmode)
        # Nothing may stop the parent between the fork and the `ensure` that ends the child.
        Thread.handle_interrupt(Object => :never) { fork_and_read(reader, writer, &block) }
      ensure
        [reader, writer].each { |end_of_pipe| end_of_pipe&.close }
      end

      private

      def fork_and_read(reader, writer, &block)
        child = begin
          Process.fork do
            reader.close
            answer_and_exit(writer, &block)
          end
        rescue SystemCallError => e
          # Out of processes or of memory.
          return Failed.new(reason: "no process could be made: #{e.message}")
        end
        writer.close
        waited = false
        begin
          answer = Thread.handle_interrupt(Object => :immediate) { read_answer(reader) }
          return answer if answer.is_a?(Failed)

          Thread.handle_interrupt(Object => :immediate) { wait_for(child) }
          waited = true
          answer
        ensure
          kill_and_wait_for(child) unless waited
        end
      end

      # In the child. `exit!` leaves at once, whatever the block did: the parent's `at_exit`
      # handlers are not the child's to run.
      def answer_and_exit(writer)
        Thread.handle_interrupt(Object => :immediate) do
          # A Ctrl-C reaches the parent and the child alike; the child just ends.
          %w[INT TERM].each { |signal| Signal.trap(signal, "SYSTEM_DEFAULT") }
          # Given an IO to stand in for, `reopen` takes its mode too: a path keeps the stream's own,
          # which a parent that sent its output to a file has set otherwise.
          null = File.open(File::NULL, "w")
          [STDOUT, STDERR].each { |stream| stream.reopen(null) }
          $stdout = STDOUT
          $stderr = STDERR
          answer = Marshal.dump(yield)
          writer.write([answer.bytesize].pack("Q>"), answer)
          writer.flush
        end
      ensure
        Process.exit!(true)
      end

      # Reads while the child writes, so a long answer cannot fill the pipe and stop both.
      def read_answer(reader)
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + @seconds
        data = "".b
        loop do
          left = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
          return Failed.new(reason: "it ran for more than #{@seconds} seconds") unless left.positive? && IO.select([reader], nil, nil, left)

          chunk = reader.read_nonblock(READ_AT_ONCE, exception: false)
          break if chunk.nil?

          data << chunk unless chunk == :wait_readable
        end
        answer_in(data)
      end

      def answer_in(data)
        size = data.unpack1("Q>") if data.bytesize >= SIZE_BYTES
        return Failed.new(reason: "its process ended with no answer") unless size && data.bytesize == SIZE_BYTES + size

        Marshal.load(data.byteslice(SIZE_BYTES, size)) # rubocop:disable Security/MarshalLoad -- written by this process's own child
      end

      def kill_and_wait_for(child)
        Process.kill(:KILL, child)
        wait_for(child)
      rescue Errno::ESRCH
        wait_for(child)
      end

      # A handler of the process's own may have waited for the child already.
      def wait_for(child)
        Process.wait(child)
      rescue Errno::ECHILD
        nil
      end
    end
  end
end
