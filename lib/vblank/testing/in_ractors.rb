# frozen_string_literal: true

require "minitest/ractor"
require_relative "../ruby_before_4_1"  # RUBY_BEFORE_4_1, read by share_constant

module VBlank
  module Testing
    # A game's tests played in ractors, set up from its test helper in one line:
    #
    #   require "vblank/testing/in_ractors"
    #   class Minitest::Test
    #     include VBlank::Testing::InRactors
    #   end
    #
    # Ractors are Ruby's way of using every core in one process: minitest-ractor plays each test in
    # one, and a test that reaches state the whole process shares is reported rather than tolerated.
    # The Rakefile does its half (RactorSettings). Including this:
    #
    # - hands every test class to the pool on a run in Ractors (minitest runs a class serially until it
    #   asks not to). Any other run plays one test at a time: minitest's own pool is threads, and
    #   threads share what VBlank keeps for each Ractor, so tests side by side there spoil each other's;
    # - freezes every fixture a test class keeps in a constant, all the way down (FrozenConstants);
    # - gives each class `read_once(name) { ... }`, a fixture made once in each Ractor, for what
    #   cannot be frozen or must stay with the core that made it (a file handle, a booted console).
    #
    # A file whose tests change the whole process on purpose (registering something, declaring a
    # class) writes minitest-ractor's own `runs_on_the_main_ractor!` at the top, with a line saying
    # why. Starting a child process is not such a change: a test in a Ractor can start one, with
    # standard output unbuffered (Testing sets it). What it cannot do is ask Ruby things only the
    # main Ractor may read, such as RbConfig.ruby for the path of Ruby itself: read that once at
    # load, into a constant.
    #
    # minitest-ractor makes most of minitest's own state shareable (Minitest::Ractor::
    # ShareableConstants), but not the diff program minitest shows a failing comparison with: see
    # .share_diff_command.
    module InRactors
      # Minitest's diff program, found once here on the main Ractor. A failing assert_equal of two
      # long strings (a cartridge's bytes, say) is shown as the output of `diff -u`, and minitest
      # looks for that program the first time a failure needs it: it reads RbConfig::CONFIG to ask
      # whether this is Windows, and keeps the answer on Minitest::Assertions. A test in a Ractor
      # may do neither, so the failure became a Ractor::IsolationError that hid what differed.
      # Found here and made shareable, it is only read in a Ractor. Running the program from a
      # Ractor works, many Ractors at once included.
      def self.share_diff_command
        command = Minitest::Assertions.diff
        Minitest::Assertions.diff = Ractor.make_shareable(command.dup) unless Ractor.shareable?(command)
      end

      share_diff_command

      # Whether this process plays its tests in Ractors, read as it loads, since methods are made as
      # the test files load and minitest-ractor reads its flag only once the run starts: --ractor
      # among the test options, or MT_RACTOR set, and no --no-ractor.
      RACTOR_RUN = (ARGV.include?("--ractor") || Minitest::Ractor::Plugin.opted_in?) && !ARGV.include?("--no-ractor")

      def self.included(test_class)
        super
        test_class.extend(FrozenConstants)
        test_class.extend(ShareableMethods)
        test_class.extend(ReadOnce)
        test_class.parallelize_me! if RACTOR_RUN
      end

      # Every method a test class makes from a block, tests written in a loop above all
      # (`BOUNDS.each { |shape, bound| define_method(:"test_#{shape}") { ... } }`), made from a
      # shareable copy of the block on a run in Ractors (RACTOR_RUN), so a test in any Ractor can
      # call it. A run that plays no test in a Ractor keeps the block as it is. A module of tests
      # several files share has it too, where share_constants_declared_in reaches the module.
      #
      # A method made from a plain block can be called only on the Ractor that made it, the main
      # one, as the file loaded: anywhere else Ruby refuses it as "defined with an un-shareable
      # Proc in a different Ractor". The copy (Ractor.shareable_proc) is the block with the values
      # it reads from around it fixed as they were, which a loop's variables are. A block that
      # reads a value that can change, or a variable set again later, cannot be copied and is
      # left as it was: the Ractor run names the test that calls it. A class that says
      # `runs_on_the_main_ractor!` first keeps its blocks as they are.
      #
      # Every block inside the copy is cut loose from its surroundings too, so a game's block in
      # such a test cannot read the loop's variables as game code: VBlank reads game code by
      # evaluating its source beside the block's variables, and Ruby refuses that ("can not access
      # variable from isolated Proc"). A test like that names the loop's value in a method of its
      # own, written out for each value, or reads it outside the game's block.
      module ShareableMethods
        def define_method(name, body = nil, &block)
          return super(name, body) if body
          return super(name, &block) unless RACTOR_RUN
          return super(name, &block) if respond_to?(:runs_on_the_main_ractor?) && runs_on_the_main_ractor?

          super(name, &InRactors.shareable_block(block))
        end
      end

      # +block+ as a shareable copy (ShareableMethods), or as it was where it cannot be copied.
      def self.shareable_block(block)
        return block if block.nil? || Ractor.shareable?(block)

        Ractor.shareable_proc(&block)
      rescue Ractor::Error
        block
      end

      # Every fixture a test class parks in a constant is frozen, all the way down, the moment it
      # is declared. Ruby tells a class when a constant is added to it, so there is nothing to
      # remember and nothing to repeat.
      #
      # It buys two things. A fixture shared by the tests in a file can no longer be changed by one
      # of them and read changed by the next, a real bug that is invisible until the day test order
      # moves. And a test in a Ractor may read a constant only when nothing in it can change.
      #
      # Two things are left alone. A nested module or class, because that is code rather than a
      # fixture. And a stream (a file, a socket, $stdout), because freezing one works and then
      # nothing can write to it again: a test that parked $stdout in a constant would take the whole
      # run down, with an error pointing somewhere else entirely.
      #
      # A block that reaches for a variable around it can never be shared, and is left as it was:
      # the Ractor run names the test that reads it. Freezing a block hands back a new one rather
      # than changing the old, so that case has to put the constant back, which re-enters here and
      # finds it shared already. A block that can be shared is, and is then cut loose from where it
      # was written, so it cannot be read as normal Ruby: one holding game code (`x += 1`, an `if`
      # on a game number) is refused when a test hands it to a game (refused by the
      # compiler). A String is interned as well (InRactors.shareable
      # says why).
      module FrozenConstants
        def const_added(name)
          super
          InRactors.share_constant(self, name)
        end
      end

      # A fixture as every Ractor may read it: +value+ frozen all the way down, and a String
      # interned besides (`-value`), which is what keeps its bytes when a test writes it out.
      #
      # Ruby's IO writes a frozen string of a few hundred bytes by moving its bytes. The first time
      # such a String is written (File.binwrite, IO#write), Ruby (4.0) hands a hidden String its
      # bytes and points the String itself at the hidden one: ObjectSpace.dump calls it "shared"
      # afterwards. That changes the fixture, which every Ractor shares, from whichever Ractor
      # writes it. Two Ractors writing the same fixture for the first time at the same moment each
      # make a hidden String, the fixture is left pointing at one of them, and the garbage
      # collector frees the other, and with it the bytes the fixture still reads. The fixture then
      # holds whatever the memory is used for next: a made-up original written to disk reads back
      # with another digest, a different one each run, and only when the tests happen to start
      # together. Ruby copies the bytes of an interned String instead of moving them, so an
      # interned fixture is never changed by a write.
      #
      # A String inside an Array, a plain Hash or a plain Data is interned too, the fixture built
      # again around it, since a test may write one of those as well (#rebuildable? says which can
      # be built again unchanged). One inside any other object is frozen as it was, so a fixture a
      # test writes to a file is a String, or held in one of those.
      #
      # Interning has no other reason, so it is only done before Ruby 4.1 (RUBY_BEFORE_4_1): the
      # bug is https://bugs.ruby-lang.org/issues/22382, fixed by 0093a0268f, which makes a write
      # leave a frozen String that is not embedded as it is. From 4.1 a fixture is only made shareable.
      def self.shareable(value)
        return (Ractor.shareable?(value) ? value : Ractor.make_shareable(value)) unless VBlank::RUBY_BEFORE_4_1
        return value if Ractor.shareable?(value) && !holds_string_to_intern?(value)

        Ractor.make_shareable(with_strings_interned(value))
      end

      # +value+ with every String in it, and in the Arrays, Hashes and Data in it, interned. +seen+
      # holds the containers already walked, so a fixture that holds itself is walked once.
      def self.with_strings_interned(value, seen = {}.compare_by_identity)
        return internable?(value) ? -value : value if value.is_a?(String)
        return value if seen.key?(value) || !rebuildable?(value)

        seen[value] = true
        case value
        when Array then value.map { |item| with_strings_interned(item, seen) }
        when Hash then value.to_h { |key, item| [with_strings_interned(key, seen), with_strings_interned(item, seen)] }
        else value.with(**value.to_h.transform_values { |item| with_strings_interned(item, seen) })
        end
      end

      # Whether +value+ holds a String that is not interned, where #with_strings_interned would find it.
      def self.holds_string_to_intern?(value, seen = {}.compare_by_identity)
        return internable?(value) && !value.equal?(-value) if value.is_a?(String)
        return false if seen.key?(value) || !rebuildable?(value)

        seen[value] = true
        parts = value.is_a?(Array) ? value : value.to_h.to_a.flatten(1)
        parts.any? { |part| holds_string_to_intern?(part, seen) }
      end

      # Whether +value+ is a container #with_strings_interned can build again with nothing changed
      # but its Strings: an Array; a Hash with no default and keys compared by value, since `to_h`
      # loses the rest; a Data whose class keeps Data's own initialize, since `with` hands one of
      # its own keywords it may not take, and it may copy the Strings it is given.
      def self.rebuildable?(value)
        case value
        when Array then true
        when Hash then value.default.nil? && value.default_proc.nil? && !value.compare_by_identity?
        when Data then value.class.instance_method(:initialize).owner == Data
        else false
        end
      end

      # Whether +string+ is one `-` interns: a plain String with no instance variables. Ruby hands
      # back a fresh copy of any other each time, which is never the interned one.
      def self.internable?(string) = string.instance_of?(String) && string.instance_variables.empty?

      private_class_method :with_strings_interned, :holds_string_to_intern?, :rebuildable?, :internable?

      # Every constant of +fixtures+, a module of fixtures shared by several test files, made
      # shareable as a test class's are: for the module's last line, once all are declared.
      def self.share_constants(fixtures)
        fixtures.constants(false).each { |name| share_constant(fixtures, name) }
      end

      # Every constant a file in +folder+ declares from now on, made shareable the moment it is
      # declared, as a test class's are. A test helper calls it once with its own folder:
      #
      #   VBlank::Testing::InRactors.share_constants_declared_in(__dir__)
      #
      # Including InRactors reaches the constants of test classes alone, since only a class Ruby
      # can tell about its constants is one that has the hook. A module of fixtures several test
      # files share (`module PaletteWalkTests; PART_OF_THE_SCREEN = [...]`), a class of helpers,
      # or a constant at the top of a test file is in no test class, and a test that reads one in
      # a Ractor is refused. This puts the hook on every module (Module#const_added), and shares
      # what a file in +folder+ declared, found by where Ruby says each was declared, so nothing
      # the library or a gem declares is touched.
      def self.share_constants_declared_in(folder)
        prefix = Ractor.make_shareable(File.join(File.expand_path(folder), ""))
        hook = Module.new
        hook.define_method(:const_added, &Ractor.shareable_proc do |name|
          super(name)
          InRactors.share_constant_declared_in(self, name, prefix)
        end)
        Module.prepend(hook)
      end

      # Constant +name+ of +holder+ made shareable when a file in +folder+ declared it. A test
      # class has shared it already (FrozenConstants), and an autoload is left to load when used.
      # A module of tests declared there makes its loop-made tests as a test class does
      # (ShareableMethods).
      def self.share_constant_declared_in(holder, name, folder)
        return if holder.autoload?(name, false)
        # Expanded, since a test file given to ruby by a relative path declares its constants there.
        file = holder.const_source_location(name, false)&.first
        return unless file && File.expand_path(file).start_with?(folder)

        value = holder.const_get(name, false)
        value.extend(ShareableMethods) if value.instance_of?(Module) && named_here?(value, holder, name)
        share_constant(holder, name) unless holder.is_a?(FrozenConstants)
      end

      # Whether module +value+ is the one constant +name+ of +holder+ declares, not another module
      # given a short name there (`B = VBlank::IR::Build`).
      def self.named_here?(value, holder, name)
        value.name == (holder.equal?(Object) ? name.to_s : "#{holder.name}::#{name}")
      end

      private_class_method :named_here?

      # Constant +name+ of +holder+ made shareable (.shareable). It is frozen in place where it can
      # be, so the constant stays the object it was and where Ruby says it was declared. Where its
      # Strings must be interned it is a new object, set again at the file and line that declared
      # it (Original::RoutineFiles reads that place). A value that cannot be shared (one holding a
      # Mutex, a block reading a variable around it) is left as it was: a test that reads it in a
      # Ractor is refused, naming the constant.
      def self.share_constant(holder, name)
        value = holder.const_get(name, false)
        return if value.is_a?(Module) || value.is_a?(IO)

        if VBlank::RUBY_BEFORE_4_1 && holds_string_to_intern?(value)
          reset_constant(holder, name, shareable(value))
        else
          Ractor.make_shareable(value)
        end
        nil
      rescue Ractor::Error
        nil
      end

      # Constant +name+ of +holder+ set to +value+ again, declared at the place the first one was:
      # a string evaluated with a file and line is the only way Ruby records a constant's place.
      def self.reset_constant(holder, name, value)
        file, line = holder.const_source_location(name, false)
        holder.module_exec(name) { |named| remove_const(named) }
        return holder.const_set(name, value) unless file

        ::Ractor.current[:vblank_constant_reset] = value
        holder.module_eval("#{name} = ::Ractor.current[:vblank_constant_reset]", file, line)
      ensure
        ::Ractor.current[:vblank_constant_reset] = nil
      end

      private_class_method :reset_constant

      # A fixture made once in each Ractor, kept under the class's name and +name+, for what cannot
      # be frozen. It is made as many times as there are workers, so it is for what is cheap or
      # cannot be shared; anything dear that can be frozen belongs in a constant.
      module ReadOnce
        def read_once(name) = ::Ractor.current[:"#{self}.#{name}"] ||= yield
      end
    end
  end
end
