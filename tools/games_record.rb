# frozen_string_literal: true

require "digest"
require "etc"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../lib/vblank/root"

# `rake games:check` — did a change to VBlank make a whole game bigger, slower to build, hungrier
# for memory, or broken?
#
# games/ keeps whole games, each a project of its own that uses the VBlank beside it. Each is
# built for each console it is for with `vblank build`, from a copy that holds no build and no
# cache, and what that cost is compared with the record in games/record.json. Then its own tests
# are run, with the checks of each console's build.
#
#   rake games:check     compare with the record, and run each game's tests
#   rake games:record    take the record again, where the game changed or a cost fell
#
# The record is of VBlank building one game as it was. A change to the game itself changes every
# number, so the record keeps a digest of the game's code and says so first.
#
# A check says each thing it finds wrong and goes on with the rest, so one run tells all of it.
module GamesRecord
  ROOT = Ractor.make_shareable(VBlank.root.to_s)
  GAMES = File.join(ROOT, "games")
  RECORD = File.join(GAMES, "record.json")
  PROBE = File.join(__dir__, "games_probe.rb")
  CONSOLES = File.join(__dir__, "games_consoles.rb")

  # What a build is counted as, in the order told. A count is the same on every run of one tree,
  # so it may not grow at all. The rest move with the machine, and may grow by so many times.
  COUNTS = %w[code data readings bodies].freeze
  CEILINGS = { "allocations" => 1.01, "instructions" => 1.10, "peak_bytes" => 1.25, "seconds" => 2.0 }.freeze

  # A measure that fell by more than this is told, so the record is taken again and a later rise
  # back to the old number is seen.
  FELL_BY = 0.95

  # The consoles whose cartridge no game's tests play: there is no checked run of them yet.
  UNPLAYED_CONSOLES = { "gba" => "Game Boy Advance" }.freeze

  # One measure of one build against its record.
  Change = Data.define(:console, :measure, :was, :now) do
    def grown? = COUNTS.include?(measure) ? now > was : now > was * CEILINGS.fetch(measure)
    def fell? = COUNTS.include?(measure) ? now < was : now < was * FELL_BY && measure != "seconds"

    def to_s = format("  %-8s %-13s %12s -> %-12s (%+.1f%%)", console, measure, was, now, ((now.fdiv(was) - 1) * 100))
  end

  # A game whose build or whose list of consoles failed, with what the build printed.
  class BuildFailed < StandardError; end

  module_function

  # The changes of the builds of one game, +now+, against those +recorded+: each a Hash of console
  # to the measures of it. A measure either side lacks is left out (a machine that cannot count
  # instructions).
  def changes(recorded, now)
    now.flat_map do |console, measured|
      (COUNTS + CEILINGS.keys).filter_map do |measure|
        was = recorded.dig(console, measure)
        Change.new(console: console, measure: measure, was: was, now: measured[measure]) if was && measured[measure]
      end
    end
  end

  # A digest of the code of the game in +dir+: what is built, not its tests.
  def digest(dir)
    files = Dir.glob("**/*.rb", base: dir).reject { |file| file.start_with?("test/", "vendor/", "build/") || file == "play.rb" }
    Digest::SHA256.hexdigest(files.sort.map { |file| "#{file}\0#{File.read(File.join(dir, file))}\0" }.join)
  end

  def games(games_dir = GAMES) = Dir.glob("*", base: games_dir).select { |name| File.file?(File.join(games_dir, name, "#{name}.rb")) }.sort

  # The consoles the game in +file+ is for, as its `VBlank.game` line names them.
  def consoles(file)
    out, err, status = unbundled { Open3.capture3(RbConfig.ruby, "-I", File.join(ROOT, "lib"), CONSOLES, file) }
    raise BuildFailed, "#{out}#{err}" unless status.success?

    JSON.parse(out.lines.last)
  end

  # What one `vblank build` of the game in +file+ for +console+ cost, from a copy of the game that
  # holds no build and no cache, with what the system's `time` says of the process.
  def probe(file, console)
    Dir.mktmpdir("vblank-games") do |dir|
      report = File.join(dir, "report.json")
      command = [*timer, RbConfig.ruby, "-I", File.join(ROOT, "lib"), "-r", PROBE,
                 File.join(ROOT, "bin", "vblank"), "build", cold_copy(file, dir), "--console", console]
      # A setting of the person's own for builds would make the record another machine's. A build's
      # record of its time (VBLANK_BUILD_STATS) is off, so what is counted is the build's alone.
      env = { "GAMES_PROBE_REPORT" => report, "VBLANK_PARALLEL" => nil, "RUBY_YJIT_ENABLE" => nil,
              "VBLANK_BUILD_STATS" => "off" }
      out, err, status = unbundled { Open3.capture3(env, *command) }
      raise BuildFailed, "#{out}#{without_time(err)}" unless status.success? && File.file?(report)

      JSON.parse(File.read(report)).merge(timed(err))
    end
  end

  # The game in +file+ copied into +dir+ without what a build left beside it. The copy is made a
  # repository of its own, so that what VBlank keeps between builds starts empty there.
  def cold_copy(file, dir)
    game = File.join(dir, "game")
    FileUtils.mkdir_p(File.join(game, ".git"))
    Dir.children(File.dirname(file)).reject { |name| %w[build .cache .git].include?(name) }.each do |name|
      FileUtils.cp_r(File.join(File.dirname(file), name), game)
    end
    File.join(game, File.basename(file))
  end

  # The system's `time`, which counts what the process did and the most memory it held.
  def timer
    return [] unless File.executable?("/usr/bin/time")

    ["/usr/bin/time", Etc.uname[:sysname] == "Darwin" ? "-l" : "-v"]
  end

  # What `time` wrote: instructions (a Mac only) and the most memory held, in bytes.
  def timed(err)
    instructions = err[/^\s*(\d+)\s+instructions retired$/, 1]
    peak = err[/^\s*(\d+)\s+maximum resident set size$/, 1]
    kilobytes = err[/Maximum resident set size \(kbytes\): (\d+)/, 1]
    { "instructions" => instructions && Integer(instructions),
      "peak_bytes" => peak ? Integer(peak) : kilobytes && (Integer(kilobytes) * 1024) }.compact
  end

  # What the build printed, without the lines `time` added after it.
  def without_time(err) = err.split(/^\s*(?:\d+\.\d+ real\s|Command being timed)/, 2).first

  def unbundled(&block) = defined?(Bundler) ? Bundler.with_unbundled_env(&block) : yield

  # A game's own tests, and the checks of its builds, in its own bundle.
  def tests_pass?(dir)
    unbundled do
      (File.file?(File.join(dir, "Gemfile.lock")) || system("bundle", "install", "--local", chdir: dir)) &&
        %w[test test:consoles].all? { |task| system("bundle", "exec", "rake", task, chdir: dir) }
    end
  end

  # The builds of the game +name+, one at a time: the measures of each console that built, and
  # what was wrong with each that did not.
  def measure(games_dir, name)
    file = File.join(games_dir, name, "#{name}.rb")
    builds = {}
    faults = []
    consoles(file).each do |console|
      $stdout.puts "Building #{name} for #{console}"
      $stdout.flush
      builds[console] = probe(file, console)
    rescue BuildFailed => e
      faults << "#{name}: the build for #{console} stopped. It said:\n#{e.message}"
    end
    [builds, faults]
  rescue BuildFailed => e
    [{}, ["#{name}: the game did not load. It said:\n#{e.message}"]]
  end

  def record(games_dir: GAMES, record_file: RECORD)
    old = File.file?(record_file) ? JSON.parse(File.read(record_file)) : {}
    faults = games(games_dir).empty? ? [no_games(games_dir)] : []
    recorded = games(games_dir).to_h do |name|
      builds, failed = measure(games_dir, name)
      faults.concat(failed)
      grown = changes(old.dig(name, "builds") || {}, builds).select(&:grown?)
      $stdout.puts "#{name}: more than the record before:", *grown unless grown.empty?
      [name, { "game" => digest(File.join(games_dir, name)), "builds" => builds }]
    end
    return tell(faults) unless faults.empty?

    File.write(record_file, "#{JSON.pretty_generate(recorded)}\n")
    $stdout.puts "Recorded #{recorded.keys.join(', ')} in #{File.basename(record_file)}."
    true
  end

  # Compares each game in +games_dir+ with +record_file+ and runs its tests, which the block does
  # where one is given (it is handed the game's folder). True where nothing is wrong.
  def check(games_dir: GAMES, record_file: RECORD, &tests)
    recorded = JSON.parse(File.read(record_file))
    present = games(games_dir)
    faults = present.empty? ? [no_games(games_dir)] : []
    (recorded.keys - present).each do |name|
      faults << "#{name} is in the record and not in games/. Put the game back, or if it was removed on purpose, run rake games:record."
    end
    present.each { |name| faults.concat(check_game(games_dir, name, recorded[name], &tests)) }
    faults.empty? || tell(faults)
  end

  # What is wrong with the game +name+, against +recorded+: nothing where it builds as recorded and
  # its tests pass.
  def check_game(games_dir, name, recorded)
    dir = File.join(games_dir, name)
    faults = []
    faults << "#{name} has no record. Run rake games:record." unless recorded
    changed = recorded && recorded["game"] != digest(dir)
    faults << "#{name} changed since its record was taken. Run rake games:record, and commit the record with the change to the game." if changed
    builds, failed = measure(games_dir, name)
    faults.concat(failed)
    faults.concat(compare(name, recorded.fetch("builds"), builds, failed)) if recorded && !changed
    passed = block_given? ? yield(dir) : tests_pass?(dir)
    faults << "#{name}: its tests failed." unless passed
    builds.each_key do |console|
      spoken = UNPLAYED_CONSOLES[console]
      $stdout.puts "#{name}: the #{spoken} cartridge was built and measured, but not played: no test checks it yet." if spoken
    end
    $stdout.puts "#{name}: as recorded." if faults.empty?
    faults
  end

  # What is wrong between the measures +recorded+ and +builds+, told apart by console: a console
  # one side lacks, and a measure that grew. A measure that fell is told and is no fault.
  def compare(name, recorded, builds, failed)
    faults = (builds.keys - recorded.keys).map { |console| "#{name}: the record has no build for #{console}. Run rake games:record." }
    faults += (recorded.keys - builds.keys).map do |console|
      "#{name}: the record has a build for #{console}, and the game was not built for it. If it was removed on purpose, run rake games:record."
    end if failed.empty?
    found = changes(recorded, builds)
    fell = found.select(&:fell?)
    grown = found.select(&:grown?)
    $stdout.puts "#{name}: less than recorded (rake games:record keeps it):", *fell unless fell.empty?
    faults << ["#{name}: more than recorded:", *grown].join("\n") unless grown.empty?
    faults
  end

  def no_games(games_dir) = "#{games_dir} holds no game: each is a folder with a file of the folder's name. Put the games back."

  def tell(faults)
    $stdout.puts "", "What is wrong:", *faults
    false
  end
end
