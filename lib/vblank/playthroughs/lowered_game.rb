# frozen_string_literal: true

module VBlank
  module Playthroughs
    # A playthrough on another way of running a game than the emulator: the interpreter, or the game
    # built as C, as JavaScript played by node, or as Ruby, or its rules alone (Native::RulesRun).
    # It answers what a playthrough asks of a running game (a frame played, a number read) the way
    # the emulator's reader does, so a script and its steering blocks need no change. Each of these
    # runs a game from start to end, asking for each frame's buttons as it goes, so the run sits in
    # a Fiber, stopped at that question, and each frame played is one answer.
    #
    # Two runs are not the same run. A frame on the console and a frame here are different moments
    # in a game that takes longer than a frame over a pass, so a script of counted frames can come
    # out differently, and one that watches or steers finishes all the same. Each repeats itself.
    class LoweredGame
      # The way that plays the cartridge itself, which is no LoweredGame.
      EMULATOR = "emulator"

      # The way with nothing to see or hear, for a bot playing one long run many times.
      LOGIC = "logic"

      # The ways, by the word `on:` takes (`vblank run --on` uses "js" for "web": see CommandLine::WAYS);
      # LoweredGame.run_for says the run each is. Names alone, so any Ractor can read them.
      RUNS = ["interpreter", "native", "web", "ruby", LOGIC].freeze

      def self.ways = [EMULATOR, *RUNS]

      # The run that plays the way +way+ names. Looked up when asked, as the lowerings load after this.
      def self.run_for(way)
        case way
        when "interpreter" then IR::Backends::Reference
        when "native" then IR::Backends::Native::HeadlessRun
        when "web" then IR::Backends::JS::HeadlessRun
        when "ruby" then IR::Backends::Ruby::HeadlessRun
        when LOGIC then IR::Backends::Native::RulesRun
        else raise KeyError, "key not found: #{way.inspect}"
        end
      end

      # The program the way +way+ needs installed, or nil for none: zig builds a game as C, and
      # node runs it as JavaScript. A command asks before it reads the game, since a big game
      # takes a minute to read and check.
      def self.program_needed(way)
        case way
        when "native", LOGIC then Messages::OutsideProgram::ZIG
        when "web" then Messages::OutsideProgram::NODE
        end
      end

      # More frames than any playing gets to: the playing decides when it is over (#finish).
      UNENDING = 1 << 30

      # Raised into the run's Fiber to end a run the playing has finished with.
      class Finished < StandardError; end

      # +speaker+ marks that somebody is listening, so a way that makes its sound as a file hands it over
      # a frame at a time (#last_frame_samples). +match+ is the match a tape replays (a Tape::Match),
      # which the interpreter plays the game as (Reference#play_as_match); the other ways have no
      # match, and a tape of one is refused before it gets here (Tape#play). +seed+ is added to the
      # game's random numbers once it has set itself up (Reference#mix_seed_after_setup), on a way that
      # takes one (Playthrough::SEEDED_WAYS); nil adds nothing. +yjit+ is whether a game built as
      # Ruby plays with YJIT (Ruby::HeadlessRun#play_with_yjit); nil is as the Ruby running this has
      # it.
      # +names_from+ is what tells where the game keeps its author's names (UnbuiltGame), asked
      # only where a name is read. +save+ is the save memory the game powers on with (an
      # IR::SaveImage), left as it is since the run takes a copy; nil is a new cartridge's. +pace+
      # sets how many frames each pass takes, on the interpreter alone (`frames_for(pass)` and
      # `setting_up`), and a step's frame is then a pass. +on_crowded_row+ is called with the words
      # for each crowd of sprites the console cannot draw, once each (#tell_crowded_rows).
      def initialize(program, way, speaker: false, match: nil, seed: nil, yjit: nil, names_from: nil, save: nil,
                     pace: nil, on_crowded_row: nil)
        @console = program.described_console
        @names_from = names_from
        @way = way
        @program = program
        @keeps_save = IR::SaveLayout.named_by?(program)
        run = LoweredGame.run_for(way)
        @run = save ? run.new(save: save.dup) : run.new
        @run.play_as_match(seed: match.seed, players: match.players) if match
        @run.mix_seed_after_setup(seed) if seed
        @run.play_with_yjit(yjit) if !yjit.nil? && @run.respond_to?(:play_with_yjit)
        @run.forgetting_moments if @run.respond_to?(:forgetting_moments)
        @speaker = speaker && @run.respond_to?(:sounding_as_played)
        @run.sounding_as_played if @speaker
        tell_crowded_rows(on_crowded_row) if on_crowded_row
        @held = []
        @frames = 0
        ask_buttons(pace)
        # Everything before the first frame happens out here, on the caller's stack. The Fiber's is
        # far smaller, and reading or building a game's tree takes a call inside a call for each
        # level of it, so a deep game overflows it.
        playing = @run.prepare_run(program, frames: UNENDING)
        @fiber = Fiber.new do
          playing.call
        rescue Finished
          nil
        end
        resume_frame # the first pass, up to its question: the game has not played a frame yet
      end

      # Play +count+ frames with the buttons of the mask +keys+ down. A game that has ended stays
      # where it ended, as a console does.
      def step(count = 1, keys: nil)
        @held = pressed(keys) if keys
        count.times do
          next unless @fiber.alive?

          resume_frame
          @frames += 1 if @fiber.alive?
        end
        self
      end

      # How many passes of the game loop have finished: every way here plays a pass a frame, and a
      # game that has ended finishes no more.
      def passes = @frames

      # The error the game stopped with as it played a frame, or nil.
      attr_reader :stopped_by

      # :yjit or :none, as the Ruby that plays a game built as Ruby reports of itself; nil for a way that
      # does not report it (the interpreter runs in this Ruby, C needs no compiler, node's is always on).
      def running_jit = (@run.running_jit if @run.respond_to?(:running_jit))

      # The variables asked for by name, in the order first asked.
      def names_asked = @names_asked ||= []

      # The game's state by the names its author gave it, as it stands now (KeptReader):
      # `game[:score]`, or `game[:play].pointer.square`.
      def [](name)
        table = @names_from&.named_state or
          raise ArgumentError, "This game's state cannot be read by name. To read it, use `game.var`."

        KeptReader.new(self, table)[name]
      end

      def var(name)
        @run.var(name).tap { names_asked << name.to_sym unless names_asked.include?(name.to_sym) }
      end

      # Every variable, list and pool of the game as they stand now (IR::Backends::Reference::ReadingBack).
      def game_state = @run.game_state

      def var?(name) = @run.var?(name)
      def raw_var(name) = @run.raw_var(name)
      def sprite(name) = @run.sprite(name)
      def background(name) = @run.background(name)
      def music_volume = @run.music_volume
      def music_playing = @run.music_playing
      def list(name) = @run.list(name)
      def pool(name, field) = @run.pool(name, field)
      def screen_width = @console.screen_width
      def screen_height = @console.screen_height
      def frame_gba = @run.screen.shown

      # Is the picture shown in blocks (`pixelate`) now? The interpreter tells.
      def picture_in_blocks? = @run.picture_in_blocks?

      # Every sprite placed and whether it can be seen, and whether the screen up shows none
      # (Reference#placed_sprites).
      def placed_sprites = @run.placed_sprites

      # The sounds and songs started by name (Reference#sounds_started).
      def sounds_started = @run.sounds_started
      def sprite_layer_off? = @run.sprite_layer_off?

      # The rows of the picture shown with more sprites on them than the console draws, each in
      # words (Reference#crowded_row_messages). The interpreter tells.
      def crowded_row_messages = @run.crowded_row_messages

      # The picture on screen written as a PNG at +path+, which is handed back, as the emulator's reader
      # writes one (Diagnostics::Verifier#screenshot): a film is made of these.
      def screenshot(path)
        Graphics::PNG.write(path, width: screen_width, height: screen_height, pixels: frame_gba)
      end

      # The same picture as a film asks for it, with no file (Diagnostics::Verifier#screen_picture).
      def screen_picture = Diagnostics::Film::Picture.new(pixels: frame_gba, width: screen_width, height: screen_height)

      # The run stopped, as a film closes a side whose frames it has taken.
      def close = finish

      # The sound of the frames just played, the two speakers' samples a moment at a time, and how
      # many moments a second that is; nothing and nil where nobody is listening or the way has none.
      def last_frame_samples = @speaker ? @run.last_frame_samples : []
      def sound_rate = (IR::Backends::Native::HeadlessRun::SOUND_RATE if @speaker)

      # The save memory as it stands now, a copy (IR::SaveImage), or nil for a game that keeps
      # nothing in it. The interpreter alone holds it as the game plays: the other ways give it
      # back only when their program ends, which a playthrough does not wait for, so nil.
      def save_memory = (@run.save.dup if @way == "interpreter" && @keeps_save)

      # The records, by name, with a save, an erase or a copy still to be written into save memory.
      def unwritten_records
        Builder::SaveJobs.unwritten_records(@program) { |name| @run.var?(name) ? @run.raw_var(name) : 0 }
      end

      # A playing that has finished, the run stopped where it stands.
      def finish
        @fiber.raise(Finished) if @fiber.alive?
      end

      private

      # A game built as Ruby tells of its crowded rows as it plays, as it does for a person. The
      # interpreter is asked after each pass. The other ways tell nothing, as their runtimes do not
      # tell of them.
      def tell_crowded_rows(told)
        if @run.respond_to?(:telling_crowded_rows)
          @run.telling_crowded_rows(&told)
        elsif @way == "interpreter"
          @crowd_telling = IR::Backends::CrowdedRows::Telling.new(told)
        end
      end

      # The run asks for the buttons of each frame, and each pass is one answer: a pass that takes
      # several frames holds the same buttons over all of them.
      def ask_buttons(pace)
        if pace
          @run.frames_each_pass { |pass| pace.frames_for(pass) }
          @run.frames_setting_up(pace.setting_up)
        end
        asked_at = nil
        @run.input_each_frame do
          if !pace || @run.frame != asked_at
            asked_at = (@run.frame if pace)
            Fiber.yield
          end
          @held
        end
      end

      # Every pass a playing plays is finished here, the first included.
      def resume_frame
        @fiber.resume
        @run.crowded_row_messages(@crowd_telling).each { |words| @crowd_telling.tell(words) } if @crowd_telling
      rescue StandardError => e
        @stopped_by = e
        raise
      end

      def pressed(keys) = Playthrough.pressable_buttons.select { |button| keys.anybits?(Playthrough.key_mask([button])) }
    end
  end
end
