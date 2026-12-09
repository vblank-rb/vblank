# frozen_string_literal: true

require "etc"

module VBlank
  module Testing
    # A game's suite played in ractors, set up from its Rakefile in one line, before its test tasks:
    #
    #   require "vblank/testing/ractor_settings"
    #   VBlank::Testing::RactorSettings.apply(ENV, roomy_heap: true)
    #
    # Ractors are Ruby's way of using every core in one process. minitest-ractor plays each test in
    # one, and a test that reaches state the whole process shares is reported rather than
    # tolerated. The game's test helper does its half (Testing::InRactors). This is the Rakefile's:
    #
    # --ractor GOES INTO TESTOPTS rather than a task's own options, because rake reads TESTOPTS IN
    # place of those options when it is set: `TESTOPTS="--name=/x/"` would play that one test without
    # Ractors, and a test could pass alone that the suite would refuse. Options that already name
    # --ractor or --no-ractor (for chasing one failure the plain way) are left as they are, matched as
    # whole words, so a pattern that happens to contain "ractor" is not taken for the flag. A run whose
    # record plays it in processes takes it out again itself (TestTask, Lowering::Run#ractors).
    #
    # Half the machine's cores, unless MT_RACTOR_WORKERS asks otherwise. A run on every core holds the
    # whole machine for its length, and is not much quicker: so much of a test run waits on things
    # other than arithmetic that half the workers finish in about the time all of them do.
    #
    # +roomy_heap+ gives the test process room to allocate before Ruby collects its garbage. Every
    # Ractor shares one heap, and a collection any of them starts stops all of them until it is done;
    # Ruby's defaults start with a small heap, which many cores building cartridges fill many times a
    # second. It is paid for in memory. A value already in the environment wins. The
    # settings go in +env+, so every program rake starts after them has them too: a Rakefile that
    # wants them for its test runs alone applies them in a task its test tasks depend on.
    module RactorSettings
      FLAGS = %w[--ractor --no-ractor].freeze
      WORKERS_SETTING = "MT_RACTOR_WORKERS"

      # Room for objects of each of Ruby's five slot sizes before the first collection.
      #
      # Memory taken outside the slots keeps Ruby's own limits. A checked run copies a picture or two
      # of the emulator's screen every frame, megabytes that die at once; with room for 256 MB to 1 GB
      # of them between collections, the dead copies piled up to several gigabytes a process, and the
      # system allocator does not give freed memory back. Ruby's limits keep that to under a gigabyte
      # in the same time.
      ROOMY_HEAP = Ractor.make_shareable({
        "RUBY_GC_HEAP_0_INIT_SLOTS" => "4000000",
        "RUBY_GC_HEAP_1_INIT_SLOTS" => "2000000",
        "RUBY_GC_HEAP_2_INIT_SLOTS" => "1000000",
        "RUBY_GC_HEAP_3_INIT_SLOTS" => "250000",
        "RUBY_GC_HEAP_4_INIT_SLOTS" => "125000"
      })

      module_function

      # Put the settings in +env+ (ENV, or a Hash in a test).
      def apply(env, roomy_heap: false)
        options = env.fetch("TESTOPTS", "").to_s
        env["TESTOPTS"] = "--ractor #{options}".strip unless options.split.intersect?(FLAGS)
        env[WORKERS_SETTING] ||= default_workers.to_s
        ROOMY_HEAP.each { |name, value| env[name] ||= value } if roomy_heap
        env
      end

      # Half the machine's cores, and one at least: how many test workers a run has unless told.
      def default_workers = [Etc.nprocessors / 2, 1].max
    end
  end
end
