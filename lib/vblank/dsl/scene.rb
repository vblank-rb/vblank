# frozen_string_literal: true

module VBlank
  module DSL
    # A scene written as a class: the scene's parts made once, in `initialize`, and what it does each
    # frame, in `update`.
    #
    # ```ruby
    # class Sea < VBlank::Scene
    #   def initialize(joypad)
    #     @joypad = joypad
    #     @diver = Diver.new(self)
    #     @bubbles = Array.new(8) { Bubble.new(self) }
    #   end
    #
    #   def update
    #     @diver.swim(@joypad)
    #     @bubbles.each(&:rise)
    #   end
    # end
    #
    # VBlank.game "DIVE", consoles: %i[gba], plain_ruby: :compiled do
    #   joypad = Joypad.new(self)
    #   sea = scene Sea, joypad
    #   shore = scene Shore, joypad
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
    # scene for that pass: it is the one on screen, and what it declared shows. A pass that runs no
    # scene's `update` shows no scene's parts. A local or an instance variable that holds one of
    # several scenes (`current` above) runs the one it holds. The scene's other public methods
    # (`sea.landed?`) are a part's methods, as any object's are.
    #
    # One scene runs in a pass: a second `update` in the same pass stops the game, naming the line,
    # since the screen shows the parts of one scene. A scene's `update` is run from the game loop, not
    # from another scene's `update`.
    #
    # ### initialize
    #
    # The `scene` line makes the scene at once, so `initialize` runs one time, while the game is built,
    # as plain Ruby, given what the line hands on after the class. It is setup, exactly as the lines of
    # the game's block above `game_loop` are. What it declares (sprites, backgrounds, text, a status bar,
    # its parts' sprites) belongs to this scene, as what `in_scene` declares does: it is on screen while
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
    # `save_data(:game) { keep part: sea }` keeps it.
    #
    # Only the plain Ruby compiler builds a scene class (`plain_ruby: :compiled` on `VBlank.game`).
    #--
    # The builder of a game on the compiler declares the scene (RubyCompiler::PerFrameVerbs#scene_of_class),
    # and its walk hands a verb asked of a scene to the game (Walk#apply).
    #++
    class Scene
      # Where the game a scene is being made for is kept while its `initialize` runs. Fiber storage, so a
      # build on another thread or Ractor has its own.
      MAKING = :vblank_scene_game # :nodoc:

      # A scene is made by a `scene` line, which hands it the game first. +game+ is the game, and the
      # rest is handed to `initialize`.
      def self.made_for(game, ...) # :nodoc:
        outer = Fiber[MAKING]
        Fiber[MAKING] = game
        new(...).tap(&:game)
      ensure
        Fiber[MAKING] = outer
      end

      # Refuses a scene made by `Sea.new`, which no game is making.
      def self.new(...)
        unless Fiber[MAKING]
          raise ArgumentError, "`#{name}.new` makes a scene outside a game. A scene is made by the game. " \
                               "To fix this, write `scene #{name}` in the game's block."
        end

        super
      end

      # The game the scene is in.
      def game = @game ||= Fiber[MAKING]

      # The game's `rand`, which Ruby's own Kernel#rand would answer before a verb asked of the scene could be handed on.
      def rand(...) = game.rand(...)

      # A verb of the game, asked of the scene, is the game's.
      def method_missing(name, ...)
        return super unless game.respond_to?(name)

        # The game's own verb, named by the game's code: this is Ruby applying it.
        game.public_send(name, ...) # rubocop:disable VBlank/ReachAround -- a verb asked of the scene, handed to the game
      end

      def respond_to_missing?(name, include_private = false) = game.respond_to?(name) || super
    end
  end
end
