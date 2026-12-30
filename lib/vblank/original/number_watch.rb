# frozen_string_literal: true

module VBlank
  module Original
    # Watches a routine run as plain Ruby (PlainUnpacking) for anything its compiled form would
    # answer differently: a number past 32 bits or with a fraction, a shift by a count below
    # nought, a division near either end of 32 bits, and a read of the machine. It sees what each
    # method of the game's gives back, the operators among them, and the number a method was asked
    # of. It gives the run up at the first.
    #
    # Its trace has no one target (no trace with one sees a method written in C give back), so
    # it must only run in a process of its own (ForkedRun): in the build's process it would stop
    # the JIT helping everything after it.
    #
    # ### Shifts
    #
    # Ruby shifts the other way for a count below nought, and a game gives an emptied number
    # (IR::Int32.shift_left). No trace shows a method's arguments, but the number shifted and the
    # answer tell the two apart: a left shift never brings a number nearer nought, and a right
    # shift never takes it farther.
    #
    # ### Division toward zero
    #
    # `division: :toward_zero` compiles `/` and `%` to round as C does, where Ruby rounds down. The
    # two differ only for an inexact division whose answer in Ruby is below nought, and a remainder
    # that is not nought and has the other sign from the number divided. Either gives the run up.
    #
    # ### Division near an end of 32 bits
    #
    # The compiled way rounds a division down by dividing `number - number % divisor`, which can
    # pass an end of 32 bits and wrap where Ruby does not (#compiled_division_may_wrap?).
    #
    # ### What is not watched
    #
    # A global such as `$$` and a constant such as `RUBY_VERSION` are read with no method call.
    #
    # A number no method gives back, such as a constant handed straight to a verb, is checked by
    # the stand-in it reaches (PlainUnpacking.check_number). Numbers in code of VBlank's own are
    # not watched: its stand-ins wrap what they work out, and a test holds them to the compiled
    # way's bytes.
    #
    # Method: our own. Nothing found runs a routine as Ruby and checks that another number model
    # would have agreed.
    class NumberWatch
      # How often the time the run has taken is looked at, by a thread of its own: a look made by
      # the watch would be calls of its own at every result.
      LOOK_AT_CLOCK_EVERY_SECONDS = 0.5

      SHIFTS = %i[<< >>].freeze
      # The methods the compiled way works out from a division rounded down.
      DIVIDES_DOWN = %i[/ div divmod ceildiv].freeze
      # The methods `division: :toward_zero` can round another way: `div` and `modulo` stay Ruby's.
      ROUNDED_TOWARD_ZERO = %i[/ % divmod].freeze
      # Methods of Kernel that read the machine or reach outside the build.
      KERNEL_READS = %i[rand srand sleep system ` spawn exec exit exit! abort gets readline readlines open test
                        caller caller_locations].freeze
      # Methods that answer another way in another process or run, whatever they are asked of.
      SEEDED_METHODS = %i[object_id __id__ hash shuffle shuffle! sample].freeze
      # Another thread, or this one's own locals. A thread the routine starts is not watched.
      THREAD_READS = %i[current new start fork].freeze
      # What asks an object about itself and reads nothing, on the objects below too.
      REFLECTION = %i[== != === equal? is_a? respond_to? class name].freeze

      # Every method a generator of random numbers has of its own, so a call on one is looked at by
      # its name and not by asking each receiver what it is. Read as a watch is made, after a game
      # has loaded what it loads.
      def self.generator_methods
        Random.ancestors.take_while { |ancestor| ancestor != Object }
              .flat_map { |ancestor| ancestor.instance_methods(false) + ancestor.private_instance_methods(false) }
              .uniq
      end

      # The objects every method of which reads the machine. The files, folders and clocks are among
      # them: the compiled way refuses a routine that names one at all (a time or a date it can
      # build is in the machine's time zone).
      def self.read_by_any_method
        [ENV, ARGV, File, IO, Dir, FileTest, Process, GC, ObjectSpace, Random, Time,
         (::Date if defined?(::Date)), (::DateTime if defined?(::DateTime)), (::Etc if defined?(::Etc))].compact
      end

      CLOCK = defined?(Process::CLOCK_PROCESS_CPUTIME_ID) ? Process::CLOCK_PROCESS_CPUTIME_ID : Process::CLOCK_MONOTONIC

      # +seconds+ is how much processor time the run may take; +division+ how the game rounds `/`
      # and `%` (:floor or :toward_zero); +library+ the folder of VBlank's own files, ending in "/".
      def initialize(seconds:, division: :floor, library: RoutineFiles::VBLANK_FOLDER)
        @seconds = seconds
        # The operators whose answers are told apart by the number they were asked of.
        @rounded_toward_zero = (division == :toward_zero ? ROUNDED_TOWARD_ZERO : []).to_h { |name| [name, true] }
        @checked_operators = (SHIFTS + DIVIDES_DOWN + @rounded_toward_zero.keys).to_h { |name| [name, true] }
        @library = library
        @reason = nil
        @out_of_time = false
        @late = false
        # The objects whose methods read the machine, looked up by identity: a receiver may be a
        # BasicObject.
        @read_by_any = {}.compare_by_identity
        NumberWatch.read_by_any_method.each { |receiver| @read_by_any[receiver] = true }
        @machine_receivers = @read_by_any.dup
        [Ractor, Ractor.current, Original, Kernel].each { |receiver| @machine_receivers[receiver] = true }
        machine_names = KERNEL_READS + SEEDED_METHODS + THREAD_READS + [:initialize] + NumberWatch.generator_methods
        @machine_methods = (machine_names - REFLECTION).to_h { |name| [name, true] }
      end

      # Why the run was given up, or nil. Set even where the routine rescued the stop itself.
      attr_reader :reason

      # Whether it was given up for the time it took, which another build may not take.
      def out_of_time? = @out_of_time

      # Runs the block with the watch on this thread.
      def watching(&)
        clock = watch_clock(Process.clock_gettime(CLOCK))
        TracePoint.new(:c_return, :return) { |point| look_at(point) }.enable(target_thread: Thread.current, &)
      ensure
        clock&.kill
      end

      private

      # The thread that marks the run late, looking at once and then every so often.
      def watch_clock(started)
        look = -> { @late = Process.clock_gettime(CLOCK) - started > @seconds }
        look.call
        Thread.new do
          loop do
            sleep(LOOK_AT_CLOCK_EVERY_SECONDS)
            look.call
          end
        end
      rescue ThreadError
        # The machine has no thread to spare now. Another build may have one, so it is not kept
        # against the routine, as a run out of time is not.
        give_up_for_time("the machine has no thread to spare for its clock")
      end

      # Every operator of the routine comes through here, and every one the stand-ins work with,
      # tens of millions of them in a big port's, and each call this makes costs as much as many of
      # the routine's own. So it asks as little as it can: the stand-ins' own results are passed
      # over early, and the common answers (a small whole number, true, false, nil) are told in one
      # method with few calls.
      #
      # A call on an object that reads the machine is looked at wherever it gives back from: VBlank
      # wraps some of them in methods of its own (Live::BuildInputs, the environment's reads).
      # Every test of a value's kind puts the kind first (`Integer === value`): a value may be a
      # BasicObject, which answers no question.
      def look_at(point)
        give_up_for_time if @late
        return if point.path.start_with?(@library) && !@machine_receivers[point.self]

        name = point.method_id
        receiver = point.self
        if @machine_receivers[receiver] || @machine_methods[name]
          reason = "`#{name}` reads the machine the build runs on" if machine_read?(point, receiver, name)
        end
        value = point.return_value
        reason ||=
          if Integer === value # rubocop:disable Style/CaseEquality -- as above
            if PlainUnpacking::WHOLE_NUMBERS === value # rubocop:disable Style/CaseEquality -- one call for both ends
              operator_reason(point, name, value) if @checked_operators[name]
            else
              "`#{name}` gives a number past 32 bits"
            end
          elsif value
            other_answer_reason(point, name, value) unless true.equal?(value)
          end
        give_up(reason) if reason
      end

      # Asked again at each method the stop unwinds, so the mark is set once and stays.
      def give_up_for_time(reason = "it ran for more than #{@seconds} seconds")
        @out_of_time ||= @reason.nil?
        give_up(reason)
      end

      # Why an answer that is no whole number gives the run up, or nil.
      def other_answer_reason(point, name, value)
        case value
        when Float, Rational, Complex then "`#{name}` gives a number that is not a whole number"
        when Array then divmod_reason(point, name, value) if name == :divmod
        end
      end

      def divmod_reason(point, name, pair)
        return "`#{name}` gives a number past 32 bits" if pair.any? { |item| Integer === item && item.bit_length > 31 } # rubocop:disable Style/CaseEquality -- as above
        return "`#{name}` gives a number that is not a whole number" unless pair.all? { |item| Integer === item } # rubocop:disable Style/CaseEquality -- as above

        operator_reason(point, name, pair.first) if @checked_operators[name]
      end

      # Why a shift or a division gives the run up, or nil.
      def operator_reason(point, name, value)
        number = point.self
        return unless Integer === number # rubocop:disable Style/CaseEquality -- the object's kind, whatever its class says

        case name
        # A count below nought, told from the number shifted and the answer. -1 shifted left gives
        # -1 both for a count of nought and, in Ruby, for one below it, so it is given up too.
        when :<<
          reversed = (number.positive? && value < number) || (number.negative? && value > number) || (number == -1 && value == -1)
          "it has a shift count below 0" if reversed
        when :>>
          "it has a shift count below 0" if (number.positive? && value > number) || (number.negative? && value < number)
        else division_reason(name, number, value) unless division_inside_ceildiv?(point, name)
        end
      end

      # Ruby writes `ceildiv` in Ruby, as a `div` by the divisor negated. The compiled way negates
      # the number instead, and the `ceildiv` itself is looked at as it gives back.
      def division_inside_ceildiv?(point, name) = name == :div && point.path == "<internal:numeric>"

      # +answer+ is what +name+ gave +number+: the quotient, or for `%` the remainder.
      def division_reason(name, number, answer)
        if DIVIDES_DOWN.include?(name) && compiled_division_may_wrap?(name, number, answer)
          "`#{name}` divides a number near the end of 32 bits, which the compiled way works out another way"
        elsif @rounded_toward_zero[name]
          differs = name == :% ? !answer.zero? && answer.negative? != number.negative? : answer.negative?
          "`#{name}` divides a number below 0, which `division: :toward_zero` rounds another way" if differs
        end
      end

      # Whether `number - number % divisor`, which the compiled way divides by the divisor to round
      # down, can pass an end of 32 bits. It can only where the quotient is below 0 and the number
      # is within one divisor of an end. The divisor is not seen, so the quotient bounds it: at
      # most `number / (-quotient - 1)`, and any size for a quotient of -1, where only a number
      # above 0 can pass. `ceildiv` is compiled as the same division of the negated number.
      def compiled_division_may_wrap?(name, number, quotient)
        if name == :ceildiv
          return true if number == IR::Int32::MIN

          number = -number
          quotient = -quotient
        end
        return false if quotient >= 0
        return number.positive? if quotient == -1

        room = number.negative? ? number - IR::Int32::MIN : IR::Int32::MAX - number
        room * (-quotient - 1) <= number.abs
      end

      def machine_read?(point, receiver, name)
        return false if REFLECTION.include?(name)
        # A Time of now shows only this: Ruby makes it with no call to the class that can be seen.
        return Time === receiver || Random === receiver if name == :initialize # rubocop:disable Style/CaseEquality -- as above
        return true if SEEDED_METHODS.include?(name) || @read_by_any[receiver] || Random === receiver # rubocop:disable Style/CaseEquality -- as above

        (Ractor.equal?(receiver) && name == :new) || games_ractor_read?(receiver, name) ||
          (name == :copies_hidden? && Original.equal?(receiver)) ||
          (THREAD_READS.include?(name) && Thread.equal?(receiver)) ||
          (KERNEL_READS.include?(name) && (Kernel.equal?(receiver) || Kernel == point.defined_class))
      end

      # A read or write of a Ractor's store that a line of the game makes. VBlank and Ruby's own
      # libraries keep things there too, which no routine is given.
      def games_ractor_read?(receiver, name)
        (Ractor.equal?(receiver) || Ractor.current.equal?(receiver)) &&
          RubyCompiler::MachineReads::RACTOR_STORE_METHODS.include?(name) &&
          RubyCompiler::MachineReads.asked_by_game?(__FILE__)
      end

      def give_up(reason)
        @reason ||= reason
        raise PlainUnpacking::GiveUp, @reason
      end
    end
  end
end
