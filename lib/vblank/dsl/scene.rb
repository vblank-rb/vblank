# frozen_string_literal: true

module VBlank
  module DSL
    # Scenes written as classes
    #
    # A scene written as a class holds the scene's parts, made once in `initialize`, and what it does
    # each frame, in `update`.
    #
    # ```ruby
    # class Sea < VBlank::Scene
    #   def initialize(speed)
    #     @x = 0
    #     @speed = speed
    #   end
    #
    #   def landed? = @x > 200
    #
    #   def update
    #     @x += @speed
    #     fill_rect @x, 40, 8, 8, :blue
    #   end
    # end
    #
    # class Shore < VBlank::Scene
    #   def update
    #     fill_rect 0, 90, 240, 8, :green
    #   end
    # end
    #
    # VBlank.game "DIVE",
    #             consoles: %i[gba],
    #             plain_ruby: :compiled do
    #   screen :bitmap
    #   sea = scene Sea, 2
    #   shore = scene Shore
    #   current = sea
    #   game_loop do
    #     current.update
    #     current = shore if sea.landed?
    #   end
    # end
    # ```
    #
    # ### Declaring and running a scene
    #
    # `scene Sea, ...` in the game's block declares the scene and gives the scene back. The game holds
    # the scene and uses it as an object; it never names it. `sea.update` in the game loop runs the
    # scene for that pass: it is the one on screen, and what it declared shows, until another
    # scene's `update` runs. A pass that runs no `update` changes nothing, so a pause that skips
    # `update` leaves the scene on screen. A local or an instance variable that holds one of
    # several scenes (`current` above) runs the one it holds. The scene's other public methods
    # (`sea.landed?`) are a part's methods, as any object's are.
    #
    # One scene runs in a pass: a second `update` in the same pass stops the game, naming the line,
    # since the screen shows the parts of one scene. A scene's `update` is run from the game loop, not
    # from another scene's `update`.
    #
    # ### The scene's settings
    #
    # A scene block's settings go on the `scene` line too, after what `initialize` is handed:
    # `scene Sea, 2, fast: false, loads_first: true`. `fast:`, `loads_first:` and `measure_holding:`
    # are the scene's (see Builder#scene), so `initialize` is never given them.
    #
    # ### initialize
    #
    # The `scene` line makes the scene at once, so `initialize` runs one time, while the game is built,
    # as plain Ruby, given what the line hands on after the class. It is setup, exactly as the lines of
    # the game's block above `game_loop` are. What it declares (sprites, backgrounds, text, a status bar,
    # its parts' sprites) belongs to this scene, so it is on screen while
    # the scene is up, and never in another scene. It cannot draw, play a sound or read a button; those
    # go in `update`.
    #
    # ### update
    #
    # `update` is the scene's body: it runs on the console in each pass the game calls it. It is game code,
    # so it is built from what the game writes, as a scene block is, and the same lines are built and
    # refused there.
    #
    # ### The game's verbs
    #
    # `self` is the scene in both, and the scene answers every verb of the game itself (`sprite`,
    # `draw_text`, `pressed`, `call`...) by handing it to the game. A Ruby developer expects to call a
    # framework's own methods bare in a subclass, as in Gosu's Window or Unity's MonoBehaviour, and a
    # part handed the scene (`Diver.new(self)`) calls those verbs on it exactly as a part handed the
    # game calls them on the game, so the parts written for scene blocks work in a scene class
    # unchanged. A method the scene class defines itself comes first, as Ruby says.
    #
    # ### The scene's numbers and start_over
    #
    # An instance variable of the scene that `update` changes is a number the game keeps, and it
    # belongs to the scene: `start_over sea` puts it back as `initialize` left it, and
    # `save_data(:game) { keep part: sea }` keeps it. Only the scene's own instance variables go
    # back. A field of a part the scene holds (a `@diver`) is not the scene's, since the
    # game or another scene may hold the part too. So where `update` changes such a field, as
    # `@diver.swim` does, the build cannot put it back, and every `start_over` and `keep part:` in
    # the game is refused, naming the field. The same holds for an Array the scene holds that the
    # game changes.
    #
    # Only the plain Ruby compiler builds a scene class (`plain_ruby: :compiled` on `VBlank.game`).
    #--
    # The builder of a game on the compiler declares the scene (RubyCompiler::PerFrameVerbs#scene_of_class),
    # and its walk hands a verb asked of a scene to the game (Walk#apply).
    #++
    class Scene
      # The key of Fiber storage that holds the game a scene is being made for, while its `initialize` runs. Fiber
      # storage, so a build on another thread or Ractor has its own.
      GAME_KEY = :vblank_scene_game # :nodoc:

      # The key of Fiber storage that holds the scene class a `scene` line is making, until its `new` runs.
      CLASS_KEY = :vblank_scene_class # :nodoc:

      # A scene is made by a `scene` line, which hands it the game first. +game+ is the game, and the
      # rest is handed to `initialize`.
      def self.new_in_game(game, ...) # :nodoc:
        outer = [Fiber[GAME_KEY], Fiber[CLASS_KEY]]
        Fiber[GAME_KEY] = game
        Fiber[CLASS_KEY] = self
        new(...).tap(&:game)
      ensure
        Fiber[GAME_KEY], Fiber[CLASS_KEY] = outer
      end

      # Refuses a scene made by `Sea.new`, which no `scene` line is making: in the game's block, or inside another
      # scene's `initialize`, where it would be no scene of the game, and its `update` a plain method of the other.
      def self.new(...)
        unless Fiber[CLASS_KEY].equal?(self)
          raise ArgumentError, "`#{name}.new` makes a scene outside a `scene` line. The game makes a scene with a " \
                               "`scene` line. To fix this, write `scene #{name}` in the game's block."
        end

        Fiber[CLASS_KEY] = nil
        super
      end

      # Does the scene class answer +name+ itself, with a method of its own or Ruby's Object's, and not by handing a
      # verb to the game? Asked by the compiler's walk of a call on a scene (RubyCompiler::Walk#scene_or_game).
      def self.answers_itself?(name)
        (method_defined?(name) || private_method_defined?(name)) && !instance_method(name).owner.equal?(Scene)
      end

      # The game the scene is in.
      def game = @game ||= Fiber[GAME_KEY]

      # The game's `rand`, which Ruby's own Kernel#rand would answer before a verb asked of the scene could be handed on.
      def rand(...) = game.rand(...)

      # A verb of the game, asked of the scene, is the game's. Only a verb: the builder of a game has methods of its own
      # that no game calls (RubyCompiler::Calls.verb?).
      def method_missing(name, ...)
        return super unless game_verb?(name)

        # The game's own verb, named by the game's code: this is Ruby applying it.
        game.public_send(name, ...) # rubocop:disable VBlank/ReachAround -- a verb asked of the scene, handed to the game
      end

      def respond_to_missing?(name, include_private = false) = game_verb?(name) || super

      # A verb of the game, or of a pack the game brought in with `uses`, which the game extends itself with.
      private def game_verb?(name)
        return game.respond_to?(name) unless game.is_a?(Builder)

        RubyCompiler::Calls.verb?(game, name) || RubyCompiler::Calls.walked_library_verb?(game, name) ||
          (game.singleton_class.method_defined?(name) && !Builder.method_defined?(name))
      end
    end
  end
end
