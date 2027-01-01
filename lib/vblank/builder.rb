# frozen_string_literal: true

# DSL verbs grouped into concern modules, each mixed into Builder below. They keep
# the flat DSL surface (every verb a top-level method) while letting each area live
# in its own file. New concerns get required here and included in the class body.
#
# A concern with game code of its own comes in the way a part of a game does, since it is written
# in normal Ruby: a name that holds a variable is changed by assigning to it, and `if` on a test
# the game makes records that test.

# Must come before the concerns: a game file among them runs its `while` loops as it loads, and a
# loop asks which game is being built.
require_relative "builder/session"

require_relative "builder/randomness"
require_relative "builder/sound"
require_relative "builder/music"
require_relative "builder/text"
require_relative "builder/word_lines"  # What a line of words showed, kept until its owner runs again
require_relative "builder/picture_fonts"
require_relative "builder/images"
require_relative "builder/color_lists"
require_relative "builder/shared_colors"
require_relative "builder/picture_groups"
require_relative "builder/table_groups"
require_relative "builder/sprites"
require_relative "builder/sprites_in_loop" # A sprite made in the game loop, on a painted screen
require_relative "builder/sprites_in_turn" # A sprite hidden or shown behind others, on a painted screen
require_relative "builder/sprites_on_two_pages" # A sprite on a tear-free screen, which keeps two pictures
require_relative "builder/sprite_import"
require_relative "builder/input"
require_relative "builder/local_view"
require_relative "builder/drawing"
require_relative "builder/places"
require_relative "builder/place_light" # A turned shape's light, written again before it is drawn
require_relative "builder/place_runs"  # Shapes drawn one after another, sorted by depth
require_relative "builder/spotlights"  # The circle a spotlight lights, a row at a time
require_relative "builder/variables"
require_relative "builder/control_flow"
require_relative "builder/scenes"
require_relative "builder/scene_parts"         # A scene class's parts, made in its initialize
require_relative "builder/collision"
require_relative "builder/tiled"
require_relative "builder/tile_runs"
require_relative "builder/canvases"
require_relative "builder/tile_pictures"
require_relative "builder/sprite_tiles"
require_relative "builder/composition"
require_relative "builder/timers"
require_relative "builder/clocks"
require_relative "builder/sampled_audio"
require_relative "builder/chip_sounds"   # chip_song, chip_effect: an old game's sound data
require_relative "builder/fm_sounds"     # instrument ..., fm: a sound with no recording
require_relative "builder/silent_sound"  # Every sound verb as nothing, for a build that leaves sound out
require_relative "builder/layers"
require_relative "builder/draw_order"
require_relative "builder/settings"
require_relative "builder/features"
require_relative "builder/chosen_starts"
require_relative "builder/parts"
require_relative "builder/save_program"
require_relative "builder/save_records"
require_relative "builder/save_half"
require_relative "builder/save_places"
require_relative "builder/save_jobs"
require_relative "builder/save_var_record"
require_relative "builder/saves"               # All four save parts held as one object, behind the save_data verb
require_relative "builder/debug"               # The probe-only verbs, defined but deliberately not mixed in
require_relative "builder/game_effects"        # uses: a game's own effect packs, for its build alone
require_relative "builder/data_packs"          # data_pack: the original's data, read through the pack made from the copy
require_relative "builder/pack_backgrounds"    # background tiles: pack[...]: the original's own tiles, map and colours
require_relative "builder/pack_tile_pictures"  # tile_pictures tiles: { pack[...] => ... }: a pack's tile taking turns through pictures
require_relative "builder/pack_poses"          # image frame: pack[...]: a pose that is one of the original's frames
require_relative "builder/pack_scores"         # notes: pack[...]: the original's songs as notes, and its instruments' settings
require_relative "builder/pack_places"         # place, shading, viewer from pack[...]: a 3D level read from the copy
require_relative "builder/shell_screens"       # shell_screen: a shell's first screen, made the game's own

module VBlank
  # The verbs of a game
  #
  # Every verb a game block can write, such as `screen`, `sprite`, `game_loop` and `beep`, is a
  # method of Builder. Each one describes part of the game and returns, and the finished
  # description is turned into a cartridge once the block ends. Because the whole game is
  # described before any of it is built, a `call` can name a `func` that is written later in
  # the block.
  #
  # ```ruby picture=still
  # VBlank.game "PIXELS", consoles: %i[gba] do
  #   screen :bitmap
  #   clear_screen rgb(3, 4, 7)
  #   fill_rect 96, 56, 32, 32, :red
  #   amber = color("#FFA000")
  #   fill_rect 112, 72, 32, 32, amber
  #   pixel 120, 80, :white
  #   halt
  # end
  # ```
  #--
  # Each DSL method builds a node in an IR tree, an in-memory description of what the program
  # does, and returns. VBlank.build lowers the finished tree once the block ends.
  #++
  class Builder
    include Randomness # seed, randomize, roll, rand, chance
    include Sound      # define_sound, beep
    include Music      # song, play_song, stop_music
    include Text       # draw_text, draw_number
    include WordLines  # what a line of words showed, kept until its owner runs again
    include PictureFonts # font pictures: / strip:, and text drawn in the game's own pictures
    include Images     # image, blit, rgb, rgb8, color
    include SharedColors # shares_colors_with: (a background that changes colours with another)
    include ColorLists # recolor (a list of sprite colours that holds other colours as the game runs)
    include PictureGroups # picture_groups (a scene's sprite pictures by room, only some of them up at a time)
    include TableGroups # table_groups (a level's tables, one group of them loaded at a time)
    include Sprites    # sprite (software + hardware, facing/frames/clip animation, hitboxes)
    include SpritesInLoop # a sprite made in the game loop, on a painted screen
    include SpritesInTurn # a sprite hidden or shown among those in front of it, on a painted screen
    include SpritesOnTwoPages # what a sprite notes of each page of a tear-free screen
    include SpriteImport # sprite art adapters (sheets, Aseprite) feeding the sprite builder
    include Input      # held, pressed, players_connected, rumble
    include LocalView  # drawing_for_local_player (what only this machine's person sees, in a networked match)
    include Drawing    # screen, pixel, fill_rect, clear_screen, draw_rect_at
    include Places     # place, viewer, draw_place (a first-person view of a place made of flat faces)
    include PlaceLight # a turned shape lit again as it is drawn
    include PlaceRuns  # shapes drawn one after another, their faces drawn farthest first
    include Variables  # set/var, add, sub, copy, clamp, variables
    include ControlFlow # game_loop, wait_vblank, hold_frame, repeat, every, after, halt, debug_halt
    include Scenes     # func, call, scene, dump_func
    include SceneParts # The refusal of in_scene, and a scene class's parts made in initialize
    include Collision  # box (overlaps? lives on the shape — Box/Sprite via Bounds)
    include Tiled      # tiles, background (tiled-graphics surface; hardware lowering to follow)
    include TileRuns   # tiles from: a list — tiles the game paints as it runs
    include Canvases   # canvas — the same, drawn into with words
    include TilePictures # tile_pictures — tiles taking turns through pictures in the cartridge
    include SpriteTiles # sprite_tiles — sprite tiles the game loads, and poses drawn from them
    include Composition # pool (a component + a pool of instances, per-instance update)
    include Timers     # timer (a hardware counter running at a chosen rate)
    include Clocks     # clock (the date and time, from the clock a cartridge carries)
    include SampledAudio # sample (a recorded PCM sound, played via Direct Sound)
    include ChipSounds # chip_song, chip_effect (sound data taken from an old game)
    include FMSounds # what instrument does with fm:
    include Layers     # layers, layer (a named place in the stack: what sits in front of what)
    include DrawOrder  # draw_in_order (sprites drawn in an order the game works out)
    include Settings   # setting (what this build was told: which floors, which screen it boots on)
    include Features   # feature? (whether this build has a part of the game a build can leave out)
    include ChosenStarts # the starts a build started in a chosen state gives variables and lists
    include SaveData   # save_data (records of the game's state, saved when the game asks for it; see Saves)
    include Parts      # part, start_over (a new game: a part of the game's state back as declared)
    include GameEffects # uses (a game's own effect packs, for its build alone)
    include DataPacks  # data_pack (the original's data, read through a pack made from the player's copy)
    include PackBackgrounds # background tiles: pack[...] (the original's own tiles, map and colours)
    include PackTilePictures # tile_pictures tiles: { pack[...] => ... } (a pack's tile taking turns through pictures)
    include PackPoses  # image frame: pack[...] (a pose that is one of the original's own frames)
    include PackScores # notes: pack[...] (the original's songs as notes, and its instruments' settings)
    include PackPlaces # place, shading, viewer from pack[...] (a 3D level read from the player's copy)
    include ShellScreens # shell_screen (a shell's first screen: its font, colours, picture, words and lines)

    # Shorthand for the IR node constructors, so DSL methods can build tree
    # nodes as terse Build.set(...) calls.
    Build = IR::Build

    # One variable the build added for the author: its name, the line that needed it, and why.
    # +local+ is the plain Ruby local it holds the number of (Value#owner_name), or nil. +bytes+ is
    # what it takes where that is not the four of one number.
    HiddenVariableNote = Data.define(:name, :source, :why, :local, :bytes) do
      def initialize(name:, source:, why:, local: nil, bytes: nil) = super
    end

    # A line of game code that gave a name a new number while it held a game variable.
    HandedNameWrite = Data.define(:name, :variable, :source)

    # A line outside game code that keeps a button's answer in +local+ for game code to read.
    KeptButton = Data.define(:local, :source)

    # Short, for a message or a debugger: Ruby's own prints every part of the build, which on a
    # large game takes minutes, and any object that holds the builder prints it too.
    def inspect = "#<VBlank::Builder>" # :nodoc:

    # @param options [Cartridge::Options] how the game is built; the Builder reads its frame
    #   pacing and the save memory it named
    # @param progress [VBlank::Messages::Progress] what a build says it is doing (see {#progress})
    # @param settings [Hash] what this build was told, read by the game with `setting` (see {Settings})
    # @param screen_as_asked [Boolean] whether this build gives the game the screen size it asks for
    #   (`screen :bitmap, size:`; see Drawing#apply_screen_size!): a computer's build that makes no
    #   cartridge. False for a console's, whose screen is fixed.
    # @param screen_size [Array, nil] a screen size already given, [width, height]: a program the
    #   library makes to show in a game's window (a shell's menu, its unpacking) takes the screen the
    #   game was given (Program#screen_size), so the window is never handed a picture of another size.
    def initialize(options: Cartridge::Options.new, progress: Messages::Progress.silent, settings: {},
                   screen_as_asked: false, screen_size: nil)
      @frame_sync = options.frame_sync
      @for_computer = options.for_computer
      @screen_as_asked = screen_as_asked
      @build_options = options # the console, variant and consoles `built_for?` answers from
      extend SilentSound if options.left_out?(:sound)
      @save_memory = options.save_memory # kilobytes the game named, or nil to let its records decide
      @settings = settings.to_h.transform_keys(&:to_sym)
      @asked_settings = Set.new
      @given_setting_kinds = {} # by name, what each given setting's text is read as
      @progress = progress
      @has_paced_loop = false  # set once a game_loop is pacing the program
      @dropped_syncs = 0       # `wait_vblank` calls the game loop already covers
      @waits_asked = 0         # `wait_vblank` and `hold_frame` calls, those left out included
      @variables = Set.new     # every variable's name, in the order the game first named it
      @free_name_numbers = {}  # name → the number #free_variable_name last found free for it
      @fraction_vars = {}      # name → fraction bits, for variables that hold a fraction (see Fraction)
      @fraction_lists = {}     # ...and the same for lists, from what `holds:` showed
      @name_vars = {}          # name → the NameSet, for variables that hold one of a set of names
      @var_declarations = {}   # name → what its first `var` started it at, and where (see Variables#var)
      @plain_locals = {}       # [source, local's name] → its PlainLocal (see #plain_local_variable)
      @list_owners = {}        # list name → the ListOwner that declared it (see #claim_list_name!)
      @collections_from_arrays = {} # list or pool name → the local of the Array that made it
      @collection_lines = {} # [:list or :pool, name] → its line (#note_collection_line)
      @array_parts = {}      # list name → the Array it is kept for (#note_array_part)
      @lists_beside = {}     # list name → the Array's list it is kept beside (#note_list_beside)
      @fixed_width_lists = [] # lists of items that take no narrower width (#note_fixed_width)
      @arrays_made_each_pass = Set.new # names of the lists an Array made as the game plays is
      @name_dispatches = []    # [dispatch node, NameSet] — filled in at finalize, once every name is known
      @scene_name_sets = []    # the NameSet of each `call` that picks a scene, checked once every name is known
      @functions = {}          # name → deferred body block (evaluated at emit time)
      @view_statements = []    # the statements of each drawing_for_local_player block (see LocalView)
      @tile_runs = []          # runs of tiles painted from a list, in declaration order (see TileRuns)
      @painted_colors = {}     # picture painted from a list → the colours its places pick (see TileRuns)
      @painted_colors_names = {} # ...and the name those colours were declared under, where they were
      @inline_tile_copies = [] # their copies where `changed` was called, moved to the frame gap at finalize
      @sprite_tile_sets = {}   # sprite_tiles name → { count:, colors:, colors_name: } (see SpriteTiles)
      @tile_pose_sets = {}     # a pose drawn from sprite tiles → the set's name
      @func_fast = {}          # name → where the author insisted the routine live (func fast:)
      @func_on_chip = {}       # name → true for a routine to run on a cartridge's chip (func on_chip:)
      @func_glyph_rows = {}    # name → where a letter's parts are, for a routine that draws one (Func#glyph_rows)
      @scene_loads_first = {}  # scene routine → true where its work waits a pass (scene loads_first:)
      @scene_measure_holding = {} # scene routine → the frames of buttons it is measured holding (scene measure_holding:)
      @dump_requests = []      # function names to disassemble from the lowered ROM
      @songs = {}              # name → Music::SongContext or Score (for build-time validation)
      @song_lists = {}         # name → the songs a `songs` list holds, in order
      @sound_enabled = false
      @debug_halted = false
      @repeat_seq = 0          # counts repeat loops, to name each one's hidden index var
      @game_whiles = 0         # how many game `while` loops are open now
      @written_out_rounds = [] # where each round now being written out records (#writing_out_round)
      @hidden_variables = 0    # counts the variables a picked value keeps its answer in
      @unique_names = Set.new  # variable names this build made unique (#unique_names)
      @hidden_variable_notes = []
      @placed_at_marks = {}.compare_by_identity # a statement #record_at put at an earlier place → that place
      @statement_marks = 0     # how many marks have been made (#statement_mark)
      @replaced_statements = {}.compare_by_identity # a statement that left the tree → the one in its place
      @step_variables = {}.compare_by_identity # routine body → why → its shared hidden variable (#step_variable)
      @held_expressions = {}   # variable name → the value node it was set to (#register_held_expression)
      @value_statements = {}.compare_by_identity # value node → the statements it needs (#register_statements_for_value)
      @open_repeat_container_counts = [] # containers each #open_repeat opened, for #close_repeat
      @handed_name_writes = []
      @kept_buttons = []
      @variables_with_no_var_line = Set.new
      @names_made_by_game = Set.new # variables named by any line but a tiled draw_number following one
      @numbers_followed_by_name = [] # [name, where] of each tiled draw_number given a name
      @unsaved_variables = Set.new # named `game_variables ..., saved: false` (Builder::SaveData)
      @nil_flag_numbers = {} # the variable the compiler made beside a number that may be nil => that number's name
      @set_each_pass = Set.new # a local of per-frame code, on the plain Ruby compiler (Builder::SaveData)
      @game_variable_marks = DSL::GameVariables::BlockMarks.new
      @part_variables = DSL::PartVariables.new
      @boolean_variables = {}   # the variables started with `true` or `false`
      @timer_seq = 0           # counts every/after timers, to name each one's hidden counter var
      @rng_seq = 0             # counts anonymous random draws, to name each one's hidden var
      @number_seq = 0          # counts draw_number calls, to name each one's hidden digit vars
      @sprite_seq = 0          # counts sprites, to name each one's hidden position/backing vars
      @images = {}             # image name → [width, height], so a sprite can size itself from its art
      @image_bounds = {}       # image name → [x, y, w, h] box around its visible (non-transparent) pixels, for collision
      @pictures = {}           # image name → its {IR::Assets::Image}, so `mirror` can turn one round
      @turned_images = {}      # [:mirrored or :upside_down, image name] → the turned picture's name, so turning one twice makes one picture
      @solid_black_images = {} # image name → its copy for a tileset that sets `black: :solid`
      @color_lists = {}        # `colors` name → its colours, see-through first, for a sprite told to draw with it
      @changing_color_lists = {} # `colors` name → what the build keeps about a list told to hold other colours (see ColorLists)
      @backdrop_list = nil     # the list the game's backdrop follows, or nil (see ColorLists#followed_backdrop_list)
      @picture_groups = {}     # `picture_groups` name → its declaration (see PictureGroups)
      @table_groups = {}       # `table_groups` name → its declaration (see TableGroups)
      @sprite_recolors = []    # every sprite's and pool's other colours, to find who draws with a changing list
      @lists_in_use = []       # each set of lists `colors_in_use` named, in the order the game counts them
      @lists_backgrounds_draw_with = {} # `colors` name → the backgrounds drawn with it, which follow it if it changes
      @tilesets = {}           # tileset name → its Tiled::Tileset
      @screen_mode = nil       # the current display mode (set by `screen`), so `sprite` picks its backend
      @sprites = []            # live software sprites, repainted after every wait_vblank
      @sprite_repaints = []    # [wait node, the software sprites declared by then], one per frame boundary
      @routine_sprites = []    # the software sprites declared inside a routine's body (see Sprites#sprite_painting_state)
      @building_routine = nil  # the routine whose body is being built, nil while the program block itself runs
      @scene_numbers = {}      # scene func name → the number that marks its body as the last scene to run
      @scene_screens = {}      # scene func name → the screen its body draws on
      @routine_end_screens = {} # func name → the screen its body ends on, picked scene or not
      @default_screen_mode = nil # the screen the program block left set, which every routine's body starts on
      @hw_sprites = []         # live hardware sprites, drawn (into the sprite table) after every wait_vblank
      @sprite_objects = []     # every sprite and pool slot object, in the order the game declared them
      @hud_objects = []        # tiled-mode text/number glyph sprites, drawn on top after every wait_vblank
      @tiled_numbers = []      # each tiled number that follows the game (TiledNumber)
      @camera_fixed_objects = [] # names of sprites declared `fixed: true`, which the tiled camera leaves where they are
      @glyph_images = {}       # [font, char, color] → a cached glyph image name (one 8x8 sprite tile per glyph)
      @wide_text_images = {}   # [width, pixels, color] → the picture of a sprite of a line of words
      @text_line_seq = 0       # counts the lines of words drawn in wide sprites, to tell them apart
      @picture_fonts = {}      # font name → Graphics::PictureFont, a font of the game's own pictures
      @pack_picture_options = {} # picture name → the image options of a picture made from a data pack's tiles
      @lettering_fonts = {}    # font name → PictureFonts::Lettering, a font of a pack's pixels with the pack left out
      @verb_owns_text = nil    # the verb drawing its own text right now (a menu's rows), rather than the author placing it
      @animations = []         # flipbook sprites, whose pose is advanced on a beat after every wait_vblank
      @pool_animations = []    # ...and posed pools, which step every instance on their own beat
      @prng_used = false       # whether the program draws random numbers (seeds the stream once)
      @boot_inits = []         # statements hoisted to program start (hidden state that must start known)
      @pinned_declarations = [] # tables and pictures declared where first asked for (#pin_declarations)
      @kept_widths = {}        # the variables kept a byte or two wide, and at which (see Builder::Variables#keep_narrow)
      @pending_conditions = [] # Conditions built but not yet used; leftovers are orphans
      @tests_thrown_away = [] # Conditions the walk met on a line of their own (see #note_test_thrown_away)
      @expressions = []        # every expression Value built, in order; the unparented ones are orphans
      @forgotten_log = []      # the expressions used since, in order (#forget_expression); a log, so an undo cuts it short
      @forgotten_expressions = {}.compare_by_identity # the same, by identity, to ask whether one is forgotten
      @untracked_expressions = [] # one list for each open with_expressions_untracked, which takes what the block builds
      @present_nodes = []      # every frame's present-objects node, filled with the full object list at finalize
      @frame_boundaries = []   # each frame's wait node, the anchor the scroll writes are inserted after at finalize
      @handler_droppable_waits = [] # each boundary a wait_vblank made that a timer's handler may not have (#drop_waits_in_handler_funcs)
      @dropped_handler_syncs = 0 # `wait_vblank` calls left out because a timer's handler reaches them
      @waits_every_pass = []   # funcs that wait each time they run and are called on every pass
      @backgrounds = {}          # name → a DeclaredBackground, everything the build learns about one (see Builder::Tiled)
      @background_handles = []   # every DSL::Background made, in the order declared
      @inline_scroll_nodes = []  # scroll nodes recorded at their call site, dropped once a frame boundary exists
      @inline_affine_nodes = []  # affine_background nodes recorded at their call site, moved to the frame boundary
      @inline_map_nodes = []     # show_map nodes recorded at their call site, dropped once a frame boundary exists
      @color_shares = []         # the declarations told shares_colors_with: (see SharedColors)
      @inline_color_nodes = []   # background_colors nodes, the same, for a layer drawn with other colours
      @inline_bar_nodes = []     # place_bar nodes, the same, for a status bar the game moves
      @inline_box_nodes = []     # box_background nodes, the same, for a background held to a box
      @bars_covering = {}        # the status bars the game tells to cover sprites, by name
      @per_frame_routines = []   # func names `once_a_frame` declared, called at every frame boundary
      @per_pass_routines = []    # func names the framework calls once a pass, after the frame boundary
      @pass_jobs = {}            # each_pass jobs by name (or their routine's, when unnamed)
      @each_frame_seq = 0        # counts once_a_frame bodies, to name each one's hidden routine
      @scene_gates = {}        # scene func name → [state_var, values] it's dispatched on (from the scene dispatch), for gating its presentation
      @current_scene_gate = nil # while a scene func's body is being built: the [state_var, values] its declarations belong to
      @building_scene = nil    # the scene func name currently being built (lets its presentation be declared inside it)
      @layer_stack = []        # the layers the program declared, back to front (see Builder::Layers)
      @shared_levels = []      # the neighbouring layers in it that share one level, each back to front
      @layers_node = nil       # ...and the node holding them, so a `layer` block can mark one see-through
      @current_layer = nil     # while a `layer` block runs: the layer its declarations belong to
      @routine_layer = {}      # routine name → [layer, what the author wrote] when it was declared inside one
      @deferred_layer = nil    # while such a routine's body is built: that pair, so a declaration in it can be refused
      @shell_screen = nil      # what the game gave for its shell's first screen (see ShellScreens)
      @shell_first_screen = false # whether this builder makes a shell's first screen, where no data pack slot may be used

      # The program the DSL builds: an IR tree of nodes that {VBlank.build}
      # lowers to a ROM. Each statement attaches to the container on top of the
      # stack — the program root, or an open control-flow block (a loop, an if, a
      # func body) while its block runs.
      # The program names the console the options name, and a Builder told none makes an unbound
      # program (see IR::Nodes::Program). The game is laid out on the screen
      # of the console the program names.
      @program = Build.program(console: options.console, variant: options.variant,
                               sprite_piece_sizes: options.sprite_piece_size.to_a,
                               players: Cartridge::Players.fewest_and_most_on_build(options.players,
                                                                                    console: options.console,
                                                                                    for_computer: options.for_computer),
                               for_computer: options.for_computer)
      @program.screen_size = screen_size if screen_size
      set_sound_settings(options)
      @console = @program.described_console
      @container_stack = [@program]
      @expanded_paths = {}  # each raw file path the build asked about, with its absolute path (#expanded_path)
      @shown_while = []     # the conditions open right here, for a declaration that is only presented under them

      # Persisted variables (from `save_var`), in declaration order — each is
      # { name:, default:, slot: }, the slot being its place in save memory. Drives
      # the one boot-time save_init and the auto-save after each change.
      @persisted = []
      @saves = nil             # the save_data records and what saves them (see Saves), made with the first
      # Must come last: plain Ruby asks the session's builder whether it records game code, and a
      # builder whose making stopped part way could not answer. A builder made by hand is made
      # the thread's current game; one a build makes is its session's already (Session.building).
      Session.make_current(self)
    end

    # The IR tree built so far (the whole program). Lets tests assert the DSL
    # constructs the right tree without lowering it to a ROM.
    attr_reader :program

    # The Session this builder builds in, which says whether its game has ended
    # (Session#take sets it).
    attr_accessor :build_session # :nodoc:

    # What this build says it is doing, for whoever is doing real work while it runs.
    #
    #   progress.step "reading the six episodes"
    #   floors.each_with_index { |floor, n| progress.report_count n + 1, floors.length, floor.name; ... }
    #
    # A build is already a run of named phases saying how far each has got (see
    # {VBlank::Messages::Progress}). Anything a game or an effect pack does while the block runs
    # happens inside one of those phases, and without this it happens namelessly — the
    # build stands there saying "reading the game" for a minute with no clue which minute
    # of it belongs to whom. This is the seam: a pack's verbs are mixed into this class,
    # and a game's block is evaluated on it, so `progress` resolves here for both, with no
    # plumbing to pass round. A game split across plain Ruby objects hands it on like any
    # other dependency.
    #
    # It is a noun, not a verb, and that distinction is deliberate. `blit` and `sprite` are
    # things a game does and belong on the teaching-facing verb surface; progress is a thing
    # the build has, and the surface a person learns should not grow a build-time member.
    #
    # The default says nothing, so nobody has to ask whether anybody is listening, and
    # nothing reported here may change what gets built: this is an observation. A pack that
    # behaved differently when somebody was watching would be a bug that only shows up in
    # the mode nobody tests.
    attr_reader :progress

    # Function names queued by dump_func, disassembled from the lowered ROM.
    attr_reader :dump_requests

    # --- Lists ---

    # Declares a list: a bounded, ordered collection whose length changes as the game runs, such as
    # a snake's body or a queue of shots. It returns a handle that you push onto, drop from, index
    # into and go through.
    #
    # ```ruby
    # body = list :body, capacity: 256
    # body.push head_cell
    # body.shift unless growing
    # ```
    #
    # `capacity` is the most it can ever hold. It is rounded up to a power of two, so that an index
    # wraps cheaply, and every build enforces that same ceiling, so a program overflows at the same
    # point everywhere.
    #
    # `holds:` sets what kind of number the list keeps, by showing one. Write a Float and the list
    # holds numbers with a fraction, exactly as writing one makes a variable hold them. A game with
    # many of something that moves in halves and quarters never has to pick a scale and carry it by
    # hand. The number is only an example, and a list still starts empty.
    #
    # `width:` sets how big one slot is, and it is the difference between a list that fits in the
    # console's fast memory and one that does not. A slot is a whole 32-bit number unless you set
    # another, and most lists do not hold anything like that much. `:byte` holds -128 to 127 and
    # `:half` holds -32768 to 32767, at a quarter and a half of the memory. A list of flags,
    # directions, which picture is showing, hit points or countdowns is a list of bytes.
    #
    # ```ruby
    # list :hurt, capacity: 64, width: :byte   # 64 bytes, not 256
    # list :speeds, capacity: 8, holds: 0.0    # numbers with a fraction
    # ```
    #
    # A narrow slot always goes below nothing, so a `:byte` holds -128 to 127 and a number that has
    # to reach past 127 asks for `:half`. A number too big for its slot keeps the low bits that fit,
    # exactly as the console does, so 200 in a `:byte` reads back as -56 on every build. Reading and
    # writing a narrow slot costs the same as a wide one. Only the memory differs.
    #
    # * `name` - the list's name, as a symbol.
    # * `capacity:` - the most items it can hold.
    # * `holds:` - an example of what it holds. A Float means it holds fractions.
    # * `width:` - how big one slot is: `:byte`, `:half` or `:word` (the default).
    # * `fast:` - where the list lives. The framework puts what a frame touches in the quick memory
    #   and lets the rest fall into the roomy one, so you almost never answer this. `false` on a
    #   list you know is cold, such as a world state read when a menu opens, gives the quick memory
    #   back to the things that are walked every frame, and `true` insists on a list the framework
    #   did not pick. It changes nothing the program does, only how long a read takes. It is the
    #   same word `func` uses for the same question about code.
    # * `full_of:` - start holding `capacity` items of this value, rather than none. It is one fill,
    #   done the moment the declaration runs, in place of a loop that pushes each item.
    #--
    # The build measures each scene with the list held at its capacity instead
    # (VBlank.warn_of_collections_that_fill). A narrow slot always goes below nothing because there
    # is no way to make it correctly: a countdown `wait -= 7` followed by `wait <= 0` really does
    # hold -4 while that test runs, and a slot that could not go below nothing would read -4 back
    # as 252 and the test would never fire. Nothing at build time can see that coming, since the
    # value is worked out as the game runs. `rom.profile` says where everything went.
    #++
    def list(name, capacity:, holds: nil, width: :word, fast: nil, full_of: nil) # :nodoc:
      claim_list_name!(name, ListOwner.new(owner: :verb, at: Messages::AuthorSource.author_file_and_line))
      declare_list(name, capacity: capacity, holds: holds, width: width, fast: fast, full_of: full_of)
    end

    # Who declared a list's name, and where, as a message names a place (`game.rb:12`): the
    # `list` verb, or a plain Ruby Array by what it belongs to.
    ListOwner = Data.define(:owner, :at)

    # Gives +name+ to +owner+, refusing a name another owner has: one list for each name, so a
    # `list :trail` and an Array `trail` would be one list, whichever line ran first.
    def claim_list_name!(name, owner)
      held = (@list_owners[name] ||= owner)
      return if held.owner == owner.owner

      raise ArgumentError, "The list name `#{name}` is used two times: at #{held.at} and at #{owner.at}. A game keeps " \
                           "one list for each name, so the two would be one list. To fix this, give one of them " \
                           "another name.#{Messages::AuthorSource.at_author_line}"
    end

    # The name of the list a plain Ruby Array is, given +name+ and
    # +owner+: +name+ itself for an Array a line of game code makes, which a line reached again
    # makes again, and the first free one of `name`, `name_2` ... for one an object holds, as an
    # object's variables are named.
    def plain_array_list_name(name, owner)
      return name.tap { claim_list_name!(name, owner) } unless owner.owner.first == :object

      free = [name, *(2..).lazy.map { |number| :"#{name}_#{number}" }.first(@list_owners.size + 1)]
                 .find { |each_name| [nil, owner.owner].include?(@list_owners[each_name]&.owner) }
      free.tap { claim_list_name!(free, owner) }
    end

    # Records that the list or pool +name+ is a plain Ruby Array the game wrote as the local
    # +local+, so a message names the Array.
    def record_collection_from_array(name, local) # :nodoc:
      @collections_from_arrays[name] = local
    end

    # Records that the list or pool +name+ was declared on +line+, for a refusal at build time: an
    # Array is made into a list where a line of the game first changes it, not where it was written.
    def note_collection_line(name, line, kind: :list) # :nodoc:
      @collection_lines[[kind, name]] ||= line
    end

    # Records that the list +name+ is kept for the Array +words+ names, beside its items or in place
    # of them, so a refusal for memory counts and names it as that Array. +struct+ names the class
    # where the list is one of the room of its objects.
    def note_array_part(name, words, struct: nil, several: false) # :nodoc:
      @array_parts[name] = IR::Nodes::Program::ArrayPart.new(words: words, struct: struct, several: several)
    end

    def array_part(name) = @array_parts[name] # :nodoc:

    def collection_line(name) = @collection_lines[[:list, name]] # :nodoc:

    # Records that the list +name+ is one the build keeps beside the Array whose list is +main+, so
    # it is in the memory that Array asks for (RubyCompiler::ArrayMemory).
    def note_list_beside(name, main) # :nodoc:
      @lists_beside[name] = main
    end

    attr_reader :lists_beside # :nodoc:

    # Records that the game can give the list +name+ no narrower width.
    def note_fixed_width(name) # :nodoc:
      @fixed_width_lists << name
    end

    # Each list or pool a plain Ruby Array made, by name, with the local the game wrote, for the
    # checks that run once the program is made (IR::Guardrails::BuildFacts).
    def collections_from_arrays = @collections_from_arrays.dup.freeze # :nodoc:

    # Records that the list +name+ is an Array the game makes again each time its line runs, so the
    # build warns that it is empty again every pass (IR::Guardrails::Checks::ListInLoop).
    #
    # An Array made under a test (`q = Array.new(3) if m == 1`) is made on the passes that pass the
    # test, which is not every pass, so it is not noted.
    def note_array_made_each_pass(name) # :nodoc:
      @arrays_made_each_pass << name unless @container_stack.any? { |node| %i[if else].include?(node.kind) }
    end

    # The names of the lists that are Arrays made as the game plays (#note_array_made_each_pass).
    def arrays_made_each_pass = @arrays_made_each_pass.dup.freeze # :nodoc:

    # How a message names the list or pool +name+ to the author: the Array the game wrote
    # (the Array `trail`), or the line of +verb+ that declared it (`list :trail`). +opening+ is
    # for the start of a sentence (The Array `trail`).
    def collection_words(name, verb: :list, opening: false) # :nodoc:
      words = Messages::MadeNames.array_words(name, @collections_from_arrays) or return "`#{verb} :#{name}`"

      opening ? words.sub(/\At/, "T") : words
    end

    # ...and a call of +method+ on it: `trail.fill`, or `list :trail.fill` for a `list` line.
    def collection_call_words(name, method, verb: :list) # :nodoc:
      local = @collections_from_arrays[name]
      local ? "`#{local}.#{method}`" : "#{verb} :#{name}.#{method}"
    end

    # The list itself, for `list` and for what declares one in its place (a plain Ruby Array).
    def declare_list(name, capacity:, holds: nil, width: :word, fast: nil, full_of: nil) # :nodoc:
      width = kept_unsigned_halves({ name => width }) { name }.fetch(name)
      # A fraction given as what the list starts full of marks it as holding fractions, as `holds:` would.
      example = holds
      example = full_of if holds.nil? && full_of.is_a?(Numeric)
      bits = list_fraction_bits(name, example)
      refuse_unsigned_half_fractions!(name, bits)
      refuse_narrow_fractions!(name, width) if bits
      # A build started in a chosen state makes it empty and then holds the items given (Game#starting_with).
      chosen = chosen_list_pushes(name, capacity, bits) if chosen_start?(name)
      full_of = nil if chosen
      # A part made by game code makes its list once, as it fills it once (#once_for_part).
      note_made_in_part(name)
      once_for_part(name) do
        record(Build.list_new(name, capacity, width: width, fast: fast,
                                              full_of: list_starting_item(name, full_of, bits)))
        chosen&.each { |push| record(push.copy) }
      end
      @fraction_lists[name] = bits if bits
      add_part_member(:list, name)
      DSL::List.new(self, name, fraction_bits: bits)
    end

    # What `full_of:` gave, as the number each item holds: a fraction multiplied up the way the
    # list keeps its items. A fraction into a list `holds:` marks as whole is refused, as a push
    # of one would be.
    def list_starting_item(name, full_of, bits)
      return nil if full_of.nil?
      unless full_of.is_a?(Numeric)
        raise ArgumentError, "`full_of:` takes the number every item starts as, like `full_of: 0`. " \
                             "`list :#{name}` was given #{full_of.inspect}."
      end
      if bits.nil? && !full_of.is_a?(Integer)
        raise ArgumentError, "`list :#{name}` holds whole numbers, and `full_of:` gives #{full_of}. " \
                             "To start it with a fraction, write `holds: 0.0` too, or leave `holds:` out."
      end

      bits ? DSL::Fraction.scale(full_of, bits) : full_of.to_i
    end

    # What `holds:` gave, as a number of fraction bits. A whole number means the same as
    # giving nothing, so it is allowed and means what it looks like.
    def list_fraction_bits(name, holds)
      return nil if holds.nil?
      unless holds.is_a?(Numeric)
        raise ArgumentError,
              "`holds:` takes an example of what the list holds, like `holds: 0.0` for " \
              "numbers with a fraction. `list :#{name}` was given #{holds.inspect}."
      end

      DSL::Fraction.bits_of(holds)
    end

    # Ship a build-time array as a read-only ROM table, read at run time by a Value
    # index. The array is plain Ruby, evaluated as the program is built, so work the
    # console can't do cheaply every frame — sine, division — is precomputed once and
    # then just looked up:
    #
    #   sin = table :sin, (0...256).map { |a| (Math.sin(a * Math::PI / 128) * 256).round }, width: :half
    #   y = sin[angle]   # a plain lookup
    #
    # `width` is the element size: :byte (8-bit), :half (16-bit), or :word (32-bit).
    # `signed` is inferred from the values (any negative makes it signed) unless you
    # set it. An out-of-range index is made safe by the read — a power-of-two table
    # wraps it (what an angle wants), any other size clamps it — so a lookup never
    # reads past the table.
    #
    # A slot of numbers from the game's data pack is given in place of the array
    # (`table :speeds, pack[:speeds]`), and then its width and sign are the slot's, never
    # inferred from what the copy holds (see Builder::DataPacks). So can a DSL::StartFileEntries,
    # for a table read from the file the game is handed as it starts; its width and sign are then
    # the ones given (a half, not signed, unless given).
    #
    # @param name [Symbol] the table's name
    # @param values [Array<Integer>, DSL::PackSlot] the whole numbers to store, computed at build time
    # @param width [Symbol, nil] :byte, :half, or :word; nil is :half (or the slot's width)
    # @param signed [Boolean, nil] force signedness; nil infers it from the values
    # @return [Table] a handle to index with []
    def table(name, values, width: nil, signed: nil)
      DSL::Condition.refuse_as_option!(:table, :signed, signed)
      return table_from_start_file(name, values, width: width || :half, signed: signed || false) if values.is_a?(DSL::StartFileEntries)

      if values.is_a?(DSL::PackSlot)
        refuse_table_unlike_slot!(name, values, width, signed)
        return table_from_pack_slot(name, values) if pack_left_out?

        width = values.layout.width
        signed = values.layout.signed
        values = pack_slot_values(values, :numbers, "table :#{name}")
      end
      values = validate_table_values!(name, values)
      bits = table_fraction_bits(values)
      # A table of numbers with a fraction is stored multiplied up, and a whole cell of
      # it no longer fits in a half — so it takes a word unless the program sets
      # another. Reads from it carry the fraction, so nothing downstream repeats it.
      width = :word if bits && (width.nil? || width == :half)
      width ||= :half
      values = values.map { |v| bits ? DSL::Fraction.scale(v, bits) : v }
      signed = values.any?(&:negative?) if signed.nil?
      check_table_values_fit!(name, values, width, signed)
      (@table_values ||= {})[name] = values
      record(Build.table(name, values, width: width, signed: signed))
      DSL::Table.new(self, name, values.length, fraction_bits: bits, width: width)
    end

    # A run of a table copied into a list at once (see List#copy_from). The loop it replaces —
    # `list[i] = table[start + i]` for each i — works out an address and makes a read and a
    # write for every entry, which is most of a frame for a few hundred of them. This is one
    # statement, so the console copies the run as a block. The list then holds exactly
    # +count+ entries; +at+ is held inside the table, so the run never reads past it.
    #
    # The two must keep their entries the same way, since a block copy moves bytes and does
    # not change one size of entry into another.
    def copy_table_run(list, table, at:, count:)
      made = declared_list_node(list.name)
      refuse_unfit_table_copy!(list, made, table, count, at)
      record(Build.list_copy(list.name, table: table.name, at: DSL::Value.node_for(at), count: count))
      ensure_var(at)
    end

    # A list set to one value in one step (see List#fill): the whole list as it is now, or
    # +count+ items from +from+. The loop it replaces sets an item at a time and works out an
    # address for each; the console sets the run a whole word at a time instead, and a byte
    # at a time only at its ends. On the console a run is held to the list's capacity; a run
    # written past that, or from before the first item, is refused here.
    def fill_list_run(list, value_node, from:, count:)
      what = collection_call_words(list.name, :fill)
      if from.nil? != count.nil?
        raise ArgumentError, "#{what} was given #{from.nil? ? 'count:' : 'from:'} alone. To fill a run, give both " \
                             "from: and count:. To fill all the items, give neither."
      end
      from, count = from.nil? ? [0, list.length] : [from, count]
      refuse_fill_outside_list!(what, declared_list_node(list.name), from, count)
      fill = Build.list_fill(list.name, from: DSL::Value.node_for(from), count: DSL::Value.node_for(count),
                                        value: value_node)
      record(guard_fill_with_count(fill))
      ensure_var(from)
      ensure_var(count)
    end

    # The interpreter works out a fill's count first and does nothing more when it is not above
    # nought (Reference#exec_list_fill), while each lowering works out the value first, so a value
    # that can stop the game, a list read out of range, would stop it on a console and not in the
    # interpreter. A fill whose value can do something and whose count is not a written number above
    # nought is recorded inside a test of its count. Returns +fill+ or the `if` around it.
    def guard_fill_with_count(fill)
      plain = ->(node) { !node.is_a?(IR::Node) || %i[int var_ref].include?(node.kind) }
      known = fill.count.is_a?(IR::Node) && fill.count.kind == :int && fill.count.value.positive?
      return fill if known || plain.call(fill.value)

      Build.if_(Build.binop(:>, fill.count.copy, Build.int(0)), fill)
    end
    private :guard_fill_with_count

    # A list the game shifts cannot be filled. Dropping the front item makes the list a ring
    # that wraps round its own memory, so a run of its items is not a run of memory to set in
    # one step. Refused once every routine is built, so a `shift` anywhere in the game is seen,
    # and both backends refuse it alike.
    def refuse_filled_shifted_lists!
      filled = @program.walk.filter_map { |node| node.name if node.kind == :list_fill }.uniq
      return if filled.empty?

      shifted = @program.walk.filter_map { |node| node.name if node.kind == :list_drop && node.from == :front }
      name = filled.find { |list| shifted.include?(list) } or return
      raise ArgumentError, "#{collection_words(name, opening: true)} is filled with `fill`, and the game also uses " \
                           "`shift` on it. A shift moves the first item, so the items are no longer one run in " \
                           "memory and `fill` cannot set them at once. To fix this, set the items one at a time " \
                           "with `[]=`, or do not use `shift` on #{collection_words(name)}."
    end

    def refuse_fill_outside_list!(what, made, from, count)
      start = DSL::Value.fixed_number(from)
      if start&.negative?
        raise ArgumentError, "#{what} was given from: #{start}. The items count from 0, so give from: 0 or more."
      end
      size = DSL::Value.fixed_number(count)
      return unless made && start && size && start + size > made.capacity

      raise ArgumentError, "#{what} sets items #{start} to #{start + size - 1}, and there is room for " \
                           "#{made.capacity} items. Give a run that ends inside that room, or give a bigger capacity."
    end

    # The node that declares the list +name+, or nil. A declaration is a statement, which an operand
    # never holds (an operand holds a value), so only the statements are looked through, not the
    # value nodes under each. It stops at the first match.
    def declared_list_node(name)
      declares = ->(node) { node.kind == :list_new && node.name == name }
      @program.each.find(&declares) || @boot_inits.find(&declares)
    end

    def refuse_unfit_table_copy!(list, made, table, count, at)
      what = collection_call_words(list.name, :copy_from)
      unless made
        raise ArgumentError, "#{what} copies into a list that is not declared. Declare it first with " \
                             "`list :#{list.name}, capacity: ...`."
      end
      unless table.is_a?(DSL::Table)
        given = table.is_a?(DSL::SpriteHandle) ? table.inspect : table.class.name.split("::").last
        raise ArgumentError, "#{what} needs a table, made with `table`. It was given #{given}."
      end
      unless count.is_a?(Integer) && count.positive?
        raise ArgumentError, "#{what} needs `count:`, a whole number written in the program, 1 or more. " \
                             "It was given #{Messages::PlainWords.words_for_given(count)}."
      end
      if DSL::Fraction.bits_of(at)
        raise ArgumentError, "#{what} starts the run at an entry of the table, and the number given to " \
                             "`at:` holds a fraction. To fix this, use `.to_i` to drop the fraction."
      end
      if count > table.length
        raise ArgumentError, "#{what} copies #{count} entries, and table :#{table.name} has #{table.length}. " \
                             "Give a count of #{table.length} or less."
      end
      if count > made.capacity
        raise ArgumentError, "#{what} copies #{count} entries, and there is room for #{made.capacity}. " \
                             "Give a capacity of #{count} or more."
      end
      refuse_mismatched_table_copy!(what, list, made, table, count)
    end

    # The copying engine counts a run in at most 65535 halves, so a run is held to 64K.
    TABLE_COPY_MOST_BYTES = 65_536

    def refuse_mismatched_table_copy!(what, list, made, table, count)
      list_width = made.width || :word
      unless table.width == list_width
        raise ArgumentError, "#{what} copies from table :#{table.name}, which keeps each entry in a " \
                             "#{table.width}. #{collection_words(list.name, opening: true)} keeps each " \
                             "item in a #{list_width}. A copy moves " \
                             "the entries as they are, so give both the same `width:`."
      end
      bytes = count * Build::ELEMENT_BYTES.fetch(list_width)
      if bytes > TABLE_COPY_MOST_BYTES
        raise ArgumentError, "#{what} copies #{bytes} bytes. One copy can move #{TABLE_COPY_MOST_BYTES} bytes " \
                             "or less. Copy the run in parts, each with a count of its own."
      end
      return if table.fraction_bits == list.fraction_bits

      table_holds, list_holds = table.fraction_bits ? ["numbers with a fraction", "whole numbers"] : ["whole numbers", "numbers with a fraction"]
      raise ArgumentError, "#{what} copies from table :#{table.name}, which holds #{table_holds}. " \
                           "#{collection_words(list.name, opening: true)} holds #{list_holds}. A copy moves the numbers as they are, so give both the same kind of number."
    end
    # Defines an entry point of raw machine instructions, as an escape hatch for what the verbs
    # cannot say.
    #
    # The block collects the instructions you emit, and they are placed in the cartridge exactly as
    # written. They are the Game Boy Advance's own (ARM) instructions, so it is for people who know
    # that processor. The block offers `nop`, an instruction that does nothing, and
    # `loop_forever`, one that branches to itself.
    #
    # ```ruby
    # entry do
    #   nop
    #   loop_forever      # the processor stays here
    # end
    # ```
    #--
    # The block runs in an EntryContext that collects the emitted bytes into a raw IR node, which
    # the backend appends to the code verbatim.
    #++
    def entry(&block)
      ctx = EntryContext.new
      ctx.instance_eval(&block)
      record(Build.raw(ctx.bytes))
    end

    # --- Finalize (VBlank.build calls this once, after the DSL block) ---

    # Refuse a setting the build was given that the game never asked for (see {Settings}).
    def check_settings_were_asked!
      problem = unasked_setting_error
      raise ArgumentError, problem if problem
    end

    # Build the IR node for every deferred function body, then check that every
    # call and case target names a function that exists. Called automatically by
    # VBlank.build after the DSL block.
    def finalize_program
      refuse_library_tests_taken_as_true!
      resolve_hash_dispatches! # a Hash given to `call` is a scene dispatch or a call by number
      convert_scene_name_dispatches # `call mode` over scene names is a scene dispatch over them
      resolve_picked_calls! # ...and so is a `call` of a scene by a name no line of the game changes
      @scene_gates = recorded_loop_gates.merge(scan_scene_gates) # which state value each scene is shown for (from the scene dispatch)
      fill_in_scene_gates! # ...which what a scene's `initialize` declared is held to

      # The program's default display mode — whatever the top-level `screen` left set.
      # Each scene starts from this, so one scene's `screen` (a tiled game) can't leak
      # into the next (a bitmap title): a scene is bitmap or tiled by what it declares,
      # or the default, never by which scene happened to be built before it. That's what
      # lets `sprite`/`draw_text`/`draw_number` pick software vs hardware per scene.
      default_screen_mode = @screen_mode
      @default_screen_mode = default_screen_mode

      emitted = {}
      emit_bodies(emitted, default_screen_mode, holding_back: true)
      number_chosen_name_starts! # every name a variable is given is known, before start_over copies its start
      refuse_parts_named_like_scenes! # every scene is declared by now
      # Every routine the game wrote is built, so nothing more can be kept in a save_data
      # record: the records are laid out now, and the routines that read them built after —
      # with the ones held back until every line of the game was read (#build_last).
      add_room_lists_to_parts # the lists of the objects in a part's Arrays are its members too
      @saves&.expand_kept_parts! # every part's members are known now
      check_saves_keep_everything!
      lay_out_save_records
      emit_bodies(emitted, default_screen_mode, holding_back: true) # the saves' routines, which start_over reads
      hide_sprites_made_late # every line of the game is read, and start_over's routine copies the starts
      emit_bodies(emitted, default_screen_mode)
      restore_pinned_declarations # every routine is built by now, so nothing more is taken back
      finalize_array_pixel_lists # ...and every Array a run shows has the list it will have
      mark_checked_stops # ...and every kind byte that is written has been
      set_default_sound_driver_rate # before the effects are laid on its wakes, while each keeps its own ticks
      lay_effects_on_wakes_unless_count_named # every sound effect list is declared by now
      put_fm_sounds_on_chip_voices # after the effects, whose parts stay recordings
      complete_late_scene_names # `call` of a Symbol in a body walked after the scene dispatches
      refuse_loop_gates_unmet! # ...and a game loop walked late picks the scenes it was given gates for
      refuse_scene_without_screen_line! # every scene's body is built by now
      refuse_painted_background_changes! # ...and so is every `screen` line
      refuse_numbers_followed_with_no_variable!
      refuse_starts_not_declared! unless starts_checked_by_compiler? # ...and so is every `var` and `list` a start can name
      refuse_setup_changes_to_shared_numbers! # ...and every line that changes a number setup handed on
      finalize_word_lines # before the passes below, which read the program for who reads a number
      drop_unwritten_handed_copies # ...and so is every line that gives a handed copy a number
      drop_unneeded_field_copies # ...and every timer's handler and bend that could change a field's number

      drop_waits_in_handler_funcs # before the finalize passes that fill in what follows each boundary
      finalize_scene_sprite_handover # first: it settles what each sprite waits for before it is painted
      finalize_shows_on_two_pages
      finalize_loop_sprites
      # Must run after the hand over and the two-page pass, and before any pass that paints a sprite.
      finalize_sprite_changes
      finalize_loop_sprite_lifts
      finalize_first_paints
      finalize_sprite_repaints
      finalize_sprite_clears
      finalize_animation_steps
      finalize_number_digits
      finalize_present_lists
      finalize_pool_stacking
      finalize_draw_orders # after the pools: a pool's numbers are copied with its things
      mark_flag_stops_unreached # a `draw_in_order` block is recorded just above, and can stop too
      finalize_camera_offsets # before the tiled camera: it reads what each `camera` shows
      finalize_tiled_camera # before the scrolls: it makes a scroll write for every background it moves
      finalize_background_scrolls
      finalize_status_bars
      finalize_background_boxes
      finalize_background_maps
      mark_scene_class_backgrounds
      finalize_held_tiles # after the maps, so its write comes before theirs in the gap
      refuse_shifted_tile_run_lists!
      refuse_filled_shifted_lists!
      refuse_set_tile_read_at_start!
      finalize_tile_copies
      finalize_solid_pictures
      link_shared_colors # before the changing lists: a sharer follows the lists its leader follows
      link_backgrounds_to_changing_lists # before the colours: it sets what those backgrounds are drawn with
      finalize_background_colors
      finalize_backdrop_list # before the lists: a list only the backdrop shows is not one nobody draws with
      finalize_changing_color_lists
      finalize_picture_groups
      finalize_table_groups
      finalize_background_affine
      finalize_layer_blend
      finalize_light_switch
      finalize_per_frame_routines
      finalize_per_pass_routines
      refuse_non_scenes_in_scene_dispatch!
      refuse_func_named_like_case_scene!
      refuse_scene_declared_after_hash!
      finalize_name_dispatches
      mark_unreached_scene_picks # every arm of every dispatch is in place
      finalize_pool_walks
      finalize_pool_colors
      finalize_place_light # before the runs, which keep a copy of each list the game writes
      finalize_place_runs # after every pass that adds drawing: each one ends a run of shapes
      finalize_unfogged_places # after the runs, whose lines are drawn lines too
      # Must run after every pass that puts work after a wait: it goes in ahead of that work.
      finalize_sprite_pages
      verify_targets_defined!
      verify_instance_routines!
      refuse_unlayered_when_scenery_in_front!
      initialize_rng_stream
      register_save_init
      finish_remade_sprites
      drop_unneeded_sprite_starts
      IR::StepsBesideTurn.apply!(@program) { |name| ensure_var(name) }
      # After the last pass that adds statements the game wrote, and before the ones that only take
      # statements out, rename a variable or add a wrap after a statement that writes it
      # (#finalize_kept_widths): the boot sets #emit_boot_inits adds write every variable once
      # more, and the pass that shares slots writes one variable for several.
      refuse_repeat_write_to_single_write!
      refuse_nested_game_loop!
      refuse_wait_in_per_frame_routines!
      note_waits_every_pass
      finalize_places_at_wait # before the boot sets, which it has nothing to do with
      complete_bounded_names # every line that writes a variable is in the program or set at power-on
      switch_sound_on_for_reached_plays # once every routine and call is built, before the boot sets
      emit_boot_inits
      return if built_again? # what follows shapes the finished program, and this one is thrown away

      read_setup_call_routines
      @shaping_put_off = @unshaped_program_allowed && shaped_only_if_kept?
      shape_program unless shaping_put_off?
    end

    # For a caller that hands this build of a game to RubyCompiler.next_build: #finalize_program
    # may then leave a build unshaped (#shape_program), and next_build shapes it should it be
    # kept.
    def allow_unshaped_program! = @unshaped_program_allowed = true

    # The last steps of #finalize_program, which shape the finished program: they leave out what it
    # does not need, place what it keeps and weigh what it holds. No step before them reads what
    # they make, and the next reading of a game learns nothing from them.
    def shape_program
      @shaping_put_off = false
      # Every room and row is in the program by now.
      RubyCompiler::ArrayMemory.set_memory_of_lists(self) if RubyCompiler.compiling?(self)
      drop_checks_known_to_pass # before the copies a check read go, so a check on a copy is still seen
      drop_starts_taken_back # after the boot sets join the program
      drop_unread_pass_locals # after the boot sets join the program, and after the copies a local fed
      draw_random_numbers_into_copies # after the copies above, which may leave a draw's copy in place
      merge_copied_routines # before the sharing below, while each copy's variables are still its own
      share_pass_local_slots # last of the passes that leave a copy out: what is left is what shares
      keep_numbers_across_self_calls # after the sharing, so what is saved is what the build keeps
      declare_save_memory
      resolve_save_data_peeks
      swap_save_stores_for_change_flags
      finalize_kept_widths
      finalize_unsigned_halves
      finalize_fractions
      finalize_sprite_readings
      finalize_background_readings
      refuse_local_player_outside_views!
      finalize_start_file_colors # last: a walk named in a routine built above makes colours too
      finalize_pack_frames
      refuse_unfilled_scene_gates!
      cap_effects_at_once_to_what_fits # last: it weighs the finished program's songs and effects
      fold_start_numbers # after every pass that reads or copies the pushes it replaces
      # For the reports that read the build back, which name an Array as the game did.
      @program.array_names = collections_from_arrays.transform_values { |words| words.dup.freeze }.freeze
      @program.collection_lines = @collection_lines.dup.freeze
      @program.array_parts = @array_parts.dup.freeze
      @program.fixed_width_lists = @fixed_width_lists.dup.freeze
      @program.given_setting_kinds = @given_setting_kinds.transform_values { |kinds| kinds.to_a.freeze }.freeze
    end

    # May a build of a game be left unshaped until it is kept? One of the plain Ruby compiler's
    # may.
    def shaped_only_if_kept? = false

    # Is the finished program still to be shaped (#shape_program)?
    def shaping_put_off? = @shaping_put_off == true

    # The numbers setup gives a list go in a table in the cartridge, copied in as a block (IR::StartTables).
    private def fold_start_numbers
      IR::StartTables.new(@program).fold!
    end

    # A routine the framework writes whose body depends on every line of the game, built only
    # once all of them are (see #finalize_program).
    def build_last(name) = (@built_last ||= []) << name

    # A build from plain Ruby has stops to mark once every line is walked
    # (RubyCompiler::PerFrameVerbs#mark_checked_stops).
    def mark_checked_stops; end
    def mark_flag_stops_unreached; end

    # Where the game keeps the value of each of its author's names, for a build from plain Ruby
    # (RubyCompiler::PerFrameVerbs#named_state_table); nil for a game with none to tell.
    def named_state_table = nil

    # The game's fonts made of its own pictures (PictureFonts), name => Graphics::PictureFont, for a
    # play that reads words off its screen (Playthroughs::ScreenText). Nothing else holds them: the
    # program has only the pictures each letter is drawn as.
    def declared_picture_fonts = @picture_fonts.dup

    # The name of each font the game wrote or measured words with, for the same play: it looks for
    # no other on the screen.
    def used_font_names = font_table.names_given

    # The name of every sprite the game declared => the names of the program's objects that draw
    # it, none for a sprite painted into the picture. The program names an object by its picture
    # where the game gave `image:`, so only this gives the author's name for it.
    def declared_sprite_objects
      declared_sprites.group_by(&:name).transform_values do |sprites|
        sprites.filter_map { |sprite| sprite.handle.object_node.name if sprite.handle.is_a?(DSL::HardwareSprite) }
      end
    end

    # Build every routine body not built yet (+emitted+ holds which are), each into a func
    # node of its own — but, +holding_back+, not the ones #build_last named.
    def emit_bodies(emitted, default_screen_mode, holding_back: false)
      held = holding_back ? (@built_last || []) : []
      # Drain rather than iterate: building one body can declare another routine — a
      # verb reached from inside a scene may declare a `once_a_frame` of its own — and
      # walking the hash directly would either miss it or raise for growing mid-loop.
      # Emitting until nothing new is pending covers however deep that goes.
      until (pending = @functions.reject { |name, _| emitted.key?(name) || held.include?(name) }).empty?
        pending.each do |name, block|
          emitted[name] = true
          emit_routine_body(name, block, default_screen_mode)
        end
      end
    end
    private :emit_bodies

    # Builds the body +block+ of the routine +name+ into a func node of its own.
    def emit_routine_body(name, block, default_screen_mode)
      # A scene's declarations belong to it: while its body is built, remember the
      # scene (so its HUD/sprites may be declared here) and the state gate that
      # scopes what it presents to when the scene is active.
      @building_scene = name if @scene_gates.key?(name)
      @current_scene_gate = @scene_gates[name]
      # ...and if this routine was written inside a `layer` block, remember which, so
      # anything it declares that wants a depth can be refused rather than quietly
      # getting none (see Layers#refuse_deferred_layer!).
      @deferred_layer = @routine_layer[name]
      @screen_mode = default_screen_mode
      @building_routine = name
      # Each routine is laid out on the game's screen until a scene's own screen line gives it
      # another (Drawing#apply_scene_screen_size!), and what one read of the size does not reach
      # the next: the game's lines have all run by now.
      laid_out = @console
      @console = @routine_screens[name] if @routine_screens&.key?(name)
      @screen_size_read = nil
      @scene_screen_line_written = false
      @scene_laid_out = @scene_routines&.[](name) # the scene this body is, by its name, or nil
      setup = begin_body_with_scene_setup(name, default_screen_mode)
      push_container(Build.func(name, fast: @func_fast[name], loads_first: @scene_loads_first[name],
                                      on_chip: @func_on_chip[name], glyph_rows: @func_glyph_rows[name],
                                      measure_holding: @scene_measure_holding[name])) do
        add_scene_setup_to_body(setup) if setup
        with_part_owners_of_routine(name) { run_block(&block) }
      end
      refuse_other_screen_in_body!(setup) if setup
      @scene_screens[name] = @screen_mode if @building_scene
      @routine_end_screens[name] = @screen_mode
      (@scenes_without_screen_line ||= []) << @scene_laid_out if @scene_laid_out && !@scene_screen_line_written
    ensure
      @console = laid_out if laid_out
      @scene_laid_out = nil
      @building_scene = nil
      @current_scene_gate = nil
      @deferred_layer = nil
      @building_routine = nil
    end
    private :emit_routine_body

    # How many `wait_vblank` calls the game loop already covered. Read by
    # VBlank.build so Checks::DroppedFrameSync can report them.
    attr_reader :dropped_syncs

    # How many `wait_vblank` calls were left out because a timer's `on_tick` reaches them.
    attr_reader :dropped_handler_syncs

    # A func that waits each time it runs and is called on every pass, and its wait's node.
    WaitEveryPass = Data.define(:routine, :node)

    # The wait and the present statement of one frame boundary (ControlFlow#emit_frame_boundary).
    FrameBoundary = Data.define(:wait_node, :present_node)

    # The funcs found by #note_waits_every_pass, for Checks::SyncInEveryPassFunc.
    attr_reader :waits_every_pass

    # The software sprites, in the order they were declared — which on a bitmap
    # screen is the order they are painted in. Read by VBlank.build so
    # Checks::StackNotHonored can compare that order against the declared stack; a
    # software sprite's layer lives on the handle rather than in the tree, so a check
    # walking the tree alone cannot see it.
    attr_reader :sprites

    # Remember that +name+ is scrolled, so its position is written once a frame in
    # the gap between frames rather than wherever the game happened to compute it.
    # +node+ is the write recorded at the call site, which finalize drops once it
    # knows there is a frame boundary to move it to. A {Background} calls this.
    def defer_scroll_write(name, x_var, y_var, node)
      declared_background(name).scroll_x = x_var
      declared_background(name).scroll_y = y_var
      @inline_scroll_nodes << node
    end

    # A status bar's place recorded where the game moved it (StatusBar#move_to), dropped once
    # there is a frame boundary to move it to, as a scroll's is (see #finalize_status_bars).
    def record_inline_bar_node(node)
      @inline_bar_nodes << node
    end

    # The variables a box the background +name+ IS HELD TO IS KEPT IN (Background#show_only_inside),
    # made the first time the game sets one: a background nobody holds to a box keeps none, and
    # its game builds as it did. All five start at 0, which is everywhere. +in_part+ is a box of
    # some size (`show_only_inside`), +whole+ one of nothing (`hide`).
    def hold_background_to_box(name, in_part: false, whole: false) # :nodoc:
      declared = declared_background(name)
      declared.boxed_in_part = true if in_part
      declared.hidden_whole = true if whole
      declared.box ||= IR::Nodes::Background.box_vars(name).each do |var|
        at_boot(Build.set(var, Build.int(0)))
        ensure_var(var)
      end
    end

    # A box written where the game set it, dropped once there is a frame boundary to move it to,
    # as a scroll's is (see #finalize_background_boxes).
    def record_inline_box_node(node)
      @inline_box_nodes << node
    end

    # A scroll of a background declared under `screen :bitmap` outside every scene, with the
    # refusal it gets if the game turns out to have no screen it could scroll on
    # (DSL::Background#refuse_scroll_on_bitmap_screen!).
    def note_painted_scroll(refusal) # :nodoc:
      @painted_scroll ||= refusal
    end

    # A change of a background declared under `screen :bitmap` in the scene routine +declared_in+,
    # with the refusal it gets if that scene turns out not to end on a screen drawn from tiles
    # (DSL::Background#refuse_painted_change!).
    def note_painted_change(declared_in, refusal) # :nodoc:
      (@painted_changes ||= []) << [declared_in, refusal]
    end

    # A cell change on a background declared `held: true`, kept until the frame boundary is
    # known (see #finalize_held_tiles).
    def note_held_tile_change(node)
      (@held_tile_changes ||= []) << node
    end

    # The variable that holds whether the status bar +name+ covers sprites, made the first time a
    # game sets it: a bar nobody tells keeps no such variable.
    def bar_covers_var(name)
      @bars_covering[name] ||= IR::Nodes::Background.bar_covers_var(name).tap { |var| ensure_var(var) }
    end

    # Remember that +name+ can be handed a whole different map, so the copy is made once a
    # frame in the gap between frames rather than wherever the game happened to name which
    # map it wants. +requested_var+ is what the game asked for; +applied_var+ is what is really
    # in the background's cells. A {Background} calls this from `show_map`.
    def defer_map_swap(name, requested_var, applied_var, node)
      declared_background(name).shown_map = requested_var
      declared_background(name).live_map = applied_var
      @inline_map_nodes << node
    end

    # A background that can be drawn with lists of colours other than the one its tiles were
    # drawn from. Hands back the statement that declared it, which is what carries those
    # lists to the backends — the same place an object carries its own. Called once, from the
    # first `draw_with`; a {Background} keeps the answer.
    # Two of its variables start out agreeing, both meaning "its own colours", so a
    # background that is told nothing on a frame writes nothing at all — which is also the
    # state the tiles are already in when the game starts. The third is a place for a backend
    # to keep whatever it needs to mark which list is showing; nought is "nothing has been
    # set yet", and what goes there otherwise is that backend's business alone.
    def make_background_recolorable(name)
      refuse_coloring_turning_background!(name)
      at_boot(Build.set(:"__bg_#{name}_colors", Build.int(IR::Build::NO_RECOLOR)))
      at_boot(Build.set(:"__bg_#{name}_live_colors", Build.int(IR::Build::NO_RECOLOR)))
      at_boot(Build.set(IR::Nodes::Background.colors_at_var(name), Build.int(0)))
      [:"__bg_#{name}_colors", :"__bg_#{name}_live_colors", IR::Nodes::Background.colors_at_var(name)].each { |v| ensure_var(v) }
      declared_background(name).node
    end

    # The colour counterpart to {#defer_map_swap}: remember that +name+ can be handed a
    # whole different list of colours, so the display's table is written once a frame in the
    # gap between frames rather than wherever the game happened to name which list it wants.
    # +requested_var+ is what the game asked for; +applied_var+ is what is really in the table.
    def defer_recolor_write(name, requested_var, applied_var, node)
      declared_background(name).shown_colors = requested_var
      declared_background(name).live_colors = applied_var
      @inline_color_nodes << node if node
    end

    # Undo {#defer_recolor_write}: +name+ has no colours of its own to write between frames. A
    # {Background} calls this once it is known to follow several lists the game changes, whose
    # own writes change its tiles (DSL::Background#follow_changing_lists!).
    def forget_recolor_write(name)
      declared_background(name).shown_colors = nil
      declared_background(name).live_colors = nil
    end

    # The affine counterpart to {#defer_scroll_write}: remember that +name+ turns or
    # resizes, so its matrix is written once a frame in the gap between frames rather
    # than wherever the game happened to change its angle or size. Called once, as soon
    # as a background is made affine (see Builder::Tiled#make_background_affine) — not
    # only from `rotate`/`scale` themselves — so the matrix stays live even for a
    # program that reaches into the angle/scale {Value}s directly (`bg.scale += 0.1`)
    # rather than through those two verbs.
    #
    # Also captures the current scene gate (whatever scene this first `rotate`/`scale`/
    # `angle` call happens inside, if any — see #gated_by_scene), so a background declared
    # and turned only inside one scene writes its matrix only while that scene is
    # active. Without this, the write would land at every frame boundary in the whole
    # program regardless of which scene is running — and BG2's affine registers are
    # never inert the way a plain scroll's are: `screen :bitmap`'s Mode 3/4 framebuffer
    # is itself rendered through these same registers, so an untouched write from an
    # affine title screen would keep distorting a bitmap gameplay scene that never asked
    # for it. A turn outside every scene, as in the game loop or in a scene never picked, leaves
    # the scenes the background is declared in as they are: a scene's own background is still
    # written only while that scene is up, and one declared outside the scenes in every scene.
    def defer_affine_write(name, angle_var, scale_var)
      background = declared_background(name)
      background.angle = angle_var
      background.scale = scale_var
      background.scene_gates = [@current_scene_gate] if @current_scene_gate
    end

    # Does :+name+ turn and resize rather than scroll? True from the line that declares
    # it on `screen :rotozoom`, where that is the only kind of layer there is, and from
    # the first `.rotate!`/`.scale` anywhere else. A {Background} handle asks this rather
    # than keeping an answer of its own, because the fact is settled in two places at two
    # moments and a copy on the handle was a second answer to keep in step.
    def background_turns?(name)
      declared_background(name).node.affine
    end

    # An affine_background write recorded at its call site (by {Background#rotate} /
    # {Background#scale}) — kept so {#finalize_background_affine} can drop it once it
    # knows there's a frame boundary to move the write to instead, the same as
    # {#defer_scroll_write}'s inline scroll nodes.
    def record_inline_affine_node(node)
      @inline_affine_nodes << node
    end

    # The size or angle a background is declared at, which is a different thing from one
    # written each frame and has to run in a different place.
    #
    # `background(:sword, ...).scale(16.0)` sets how big the picture STARTS. At the top of
    # a program that is also where it runs, because the top of a program runs once — but a
    # scene's body is reached on every frame that scene is up, so the same line there put
    # the size back at the top of every frame and whatever was easing it got one step and
    # no more. So it goes to boot, which is the promise `var` already makes about the value
    # it is declared with, wherever it is declared.
    def set_at_boot(var, value)
      at_boot(Build.set(var, Build.int(value)))
    end

    # The point a background turns around, in screen pixels — kept with the background
    # rather than with one turn, because a picture turns around one point however many
    # times the game turns it (see {Background#turns_around}). Every write of that
    # background's matrix carries it, so there is nowhere for a second answer to live.
    #
    # +map_point+ is the point of the background's own map that sits there, or nil for a map
    # hung from the screen's corner, whose point there is the same two numbers.
    def set_background_pivot(name, x, y, map_point: nil)
      declared_background(name).pivot = [x, y]
      declared_background(name).pivot_map_point = map_point
    end

    # The last statement recorded into the block being built, or nil where nothing has been
    # recorded into it yet. What it answers is whether a call continues a declaration or
    # comes after it — `background(...).scale(16.0)` is one line and one declaration, where
    # a `scale` further down the same scene is a write that frame makes.
    def last_statement
      @container_stack.last.children.last
    end

    # Is +statement+ the one recorded last in the open container?
    def last_statement?(statement) = @container_stack.last.children.last.equal?(statement)

    # Remember this frame boundary, so the per-frame scroll writes can be inserted
    # just after it at finalize. Which backgrounds scroll isn't known yet — one may
    # be scrolled further down the loop body, or inside a scene built later — so the
    # spot is marked now and filled at the end.
    #
    # The wait itself is the anchor, not a position: other statements around it come
    # and go before finalize is done (a program with no sprites has its present-
    # objects statement removed), and an index recorded now would no longer point
    # where it was meant to.
    def mark_frame_boundary(wait_node)
      @frame_boundaries << wait_node
    end

    # --- Handle hooks ---
    # The Value / Condition / Branch / List classes call these back into the
    # builder to record their statements at the current build point.

    # The hook behind Condition#record_branch: record an `if`
    # node from an already-built condition node and gather the block's statements
    # into it, returning the node so an `else` can attach to it. A {Condition}
    # calls this; a game writes `if`, not this.
    def record_conditional(cond_node, &block)
      if_node = Build.if_(cond_node)
      push_container(if_node) do
        run_block(&block)
      end
      if_node
    end

    # The hook a handle uses to append one of its own statement operations at the
    # current build point — a {List}'s push, a {Sprite} painting itself onto the screen
    # and taking itself off again — the counterpart to how a {Value}'s mutators record
    # through the builder's verbs.
    #
    # It skips the layer rules a flat DSL verb goes through, and that is the whole
    # difference between the two. A handle doing its own work is never a brushstroke
    # somebody wrote inside a `layer` block: a software sprite paints itself with the
    # same node an author's `blit` builds, and refusing the sprite for the sake of the
    # `blit` would refuse the very thing a layer is for.
    def record_statement(node)
      attach(node)
    end

    # The statement recorded last in the open container, for a handle that marks what it just
    # recorded through a verb (Pool#each marks its repeat as a walk). An internal hook, not a verb.
    def last_recorded_statement = @container_stack.last.children.last

    # How many statements #at_boot has been given. An internal hook, not a verb.
    def boot_count = @boot_inits.size

    # A `sprite` line of the game loop, or of a scene or `func` body, is a new sprite in Ruby each
    # time it runs, so the line sets the sprite's start state again where it runs: +booted+ is
    # #boot_count before the line made +sprite+. State a game gives the sprite later, only allocated
    # when a verb first uses it (a turn, a size, a list of colours, a layer), is added at the end of
    # the build (#finish_remade_sprites). An internal hook of RubyCompiler::Walk, not a verb.
    def record_sprite_start_again(sprite, booted)
      # A sprite of a painted screen keeps where it was last drawn beside its place, which the
      # painter erases by: setting that again where the line runs leaves the old picture behind.
      # Only a sprite the console draws (HardwareSprite) is set again.
      return unless sprite.respond_to?(:state_variable_prefix)

      # A flipbook's beat (its picture and its counter) is kept running by the frame, not by the
      # line: set again each pass, a sprite that changes picture every few passes never would.
      beat = @animations.flat_map { |animation| [animation[:pose], animation[:tick]] }
      last = nil
      starts = line_starts_of(sprite, booted)
      starts.each do |start|
        next if beat.include?(start.var) || @shown_by_test&.include?(start.var) # the line has read its test

        last = record_statement(start.copy)
        (@sprite_start_again ||= []) << last
      end
      return unless last

      (@remade_sprites ||= []) << RemadeSprite.new(after: last, prefix: sprite.state_variable_prefix,
                                                   line_variables: starts.to_set(&:var))
    end

    # The power-on statements a `sprite` line gave the variables of +sprite+, +booted+ being
    # #boot_count before the line. An internal hook, not a verb.
    def line_starts_of(_sprite, booted) = @boot_inits.drop(booted).select { |start| start.kind == :set }

    # A `sprite` line that may not have run by the first frame. +shown+ is the variable of whether
    # its sprite is on the screen, +shows+ the statement of the line that sets it, +added+ true
    # where that statement is there for this alone, and +scene+ the scene whose body the line is in,
    # or nil.
    LateSpriteLine = Data.define(:shown, :shows, :added, :scene)

    # A `sprite` line made +sprite+, +booted+ being #boot_count before the line. Ruby has no sprite
    # before the line runs, so where the first pass can end before it has, the sprite starts hidden
    # and the line shows it. Which lines those are is known once every body is built
    # (#hide_sprites_made_late). An internal hook of RubyCompiler::Walk, not a verb.
    def note_sprite_line(sprite, booted)
      return unless recording_late_line?

      shown = sprite.shown_variable
      start = line_starts_of(sprite, booted).find { |each| each.var == shown }
      return unless start && start.value.kind == :int && start.value.value == 1

      # Where the line sets the sprite's start again (#record_sprite_start_again), it shows it too.
      again = @sprite_start_again&.reverse_each&.find { |each| each.var == shown }
      shows = again || record_sprite_shown(sprite, IR::Build.set(shown, IR::Build.int(1)))
      (@late_sprite_lines ||= []) << LateSpriteLine.new(shown: shown, shows: shows, added: again.nil?, scene: @current_scene_gate && @building_routine)
    end

    # Records +shows+, the statement that marks +sprite+ as on the screen. Where a line of the game
    # loop paints the sprite (SpritesInLoop), it goes before that, which paints a shown sprite only.
    private def record_sprite_shown(sprite, shows)
      line = sprite.line_node
      return record_statement(shows) unless line

      insert_beside(line, 0, [shows])
      shows
    end

    # Is what is recorded now anything but a line straight in setup, in the game loop or in the body
    # of a scene, which runs on the first pass there is of each?
    private def recording_late_line?
      building_callable_routine? || @container_stack.size > 2 || !%i[loop func].include?(@container_stack[1]&.kind || :loop)
    end

    # Hides from power-on each sprite whose line may not have run by the end of the first pass, or,
    # in a scene's body, of the scene's first pass: a scene shows its sprites only while it is up. A
    # sprite that is never hidden is one no line changes, which a console writes once and not on
    # every pass (IR::Movement), so the others are left as they are.
    private def hide_sprites_made_late
      lines = (@late_sprite_lines || []).select { |line| in_program?(line.shows) }
      return if lines.empty?

      pass = IR::FirstPass.new(@program, starts: @boot_inits, each_frame: @per_frame_routines + @per_pass_routines)
      ran = Hash.new { |known, scene| known[scene] = scene ? pass.of_scene(scene) : pass.of_program }
      lines.group_by(&:shown).each do |shown, of_sprite|
        always = of_sprite.any? { |line| ran[line.scene].include?(line.shows) }
        always ? of_sprite.each { |line| line.shows.parent.children.delete_if { |child| child.equal?(line.shows) } if line.added } : start_hidden(shown, of_sprite)
      end
    end

    private def start_hidden(shown, lines)
      @boot_inits.map! { |start| start.kind == :set && start.var == shown ? IR::Build.set(shown, IR::Build.int(0)) : start }
      # The statement is needed now: it is no longer one to drop where nothing else writes it
      # (#drop_unneeded_sprite_starts).
      @sprite_start_again&.reject! { |start| lines.any? { |line| line.shows.equal?(start) } }
    end

    private def in_program?(node)
      node = node.parent while node.parent
      node.equal?(@program)
    end

    # The sprite line a body runs again: the statement that ends the sprite's start state, the start
    # of the names of the sprite's own variables, and those of them the line itself starts.
    RemadeSprite = Data.define(:after, :prefix, :line_variables)

    # Puts the start of each turn, size, colours and layer a game gave a sprite a body makes after
    # the statements of its line (#record_sprite_start_again). Runs before #emit_boot_inits.
    def finish_remade_sprites
      (@remade_sprites || []).each do |remade|
        starts = @boot_inits.select do |start|
          start.kind == :set && start.var.start_with?(remade.prefix) && !remade.line_variables.include?(start.var)
        end
        parent = remade.after.parent
        at = parent&.children&.index { |child| child.equal?(remade.after) } or next
        starts.reverse_each do |start|
          again = start.copy
          parent.insert_child(at + 1, again)
          (@sprite_start_again ||= []) << again
        end
      end
    end

    # Takes out the statements that set a sprite's variables again where its line runs
    # (#record_sprite_start_again) when they give a written number and nothing else ever writes the
    # variable: it holds its start, so setting it again changes nothing, and a sprite no number of
    # which changes is a still one (IR::Movement). A start the game works out stays, since it can
    # be another number on the next run of the line. A program with raw instructions keeps them
    # all. Runs after #finish_remade_sprites and before #emit_boot_inits.
    def drop_unneeded_sprite_starts
      starts = @sprite_start_again
      return if starts.nil? || starts.empty? || @program.walk.any? { |node| node.kind == :raw }

      ours = starts.to_h { |start| [start, true] }.compare_by_identity
      written = @program.walk.reject { |node| ours.key?(node) }.flat_map { |node| IR::Movement.written_by(node) }.to_set
      kept, dropped = starts.partition { |start| start.value.kind != :int || written.include?(start.var) }
      dropped.each { |start| start.parent.children.delete_if { |child| child.equal?(start) } }
      IR::SunkStarts.sink!(kept)
    end

    # Record a container node and run +block+ to fill its children — the hook a handle
    # reaches for to attach a body from outside the builder (e.g. Timer#on_tick). Lives
    # in the core, not a concern, so it isn't scanned as a DSL verb. Returns the node.
    def record_container(node, &block)
      push_container(node) { run_block(&block) }
      node
    end

    # Records +block+ as what timer +name+ runs at each tick (Timer#on_tick). A hook of its own, so a game on the
    # plain Ruby compiler has the block walked as game code (RubyCompiler::PerFrameVerbs#record_timer_tick).
    def record_timer_tick(name, &block) = record_container(IR::Build.on_timer(name), &block)

    # A reusable hidden variable a handle can round-trip a read-modify-write through —
    # e.g. a {FieldRef} mutating a pool slot (load the slot, apply a Value mutator, store
    # it back). One is enough: such mutations are sequential statements, never nested.
    # An internal hook like #record_statement / #ensure_var, not a DSL verb.
    def field_scratch_var
      @field_scratch ||= begin
        name = :__field_scratch
        ensure_var(name)
        name
      end
    end

    # The table of sines a viewer turned by a worked-out angle reads (IR::ViewerMotion::SINES),
    # declared the first time one is, with the scratch variables +scratch+ that turn works in. It
    # goes at the top of the program wherever the turn is written, as a table a game declares
    # does, so a game whose viewers only turn by written angles carries neither. An internal hook
    # like #field_scratch_var, not a DSL verb.
    def declare_viewer_sines_with_scratch(scratch)
      scratch.each { |name| ensure_var(name) }
      @viewer_sines ||= declare_viewer_table(Messages::MadeNames.make(:viewer_sines), IR::ViewerMotion::SINES)
    end

    # What finds an angle for a viewer told to look somewhere: the table of arctangents, its
    # variables and its routine (IR::ViewerViews::Angles), made the first time a game needs it. An
    # internal hook like #field_scratch_var, not a DSL verb.
    def viewer_angles
      @viewer_angles ||= begin
        names = %i[routine table up along out ratio].to_h { |part| [part, Messages::MadeNames.make(:viewer_angles, part: part)] }
        angles = IR::ViewerViews::Angles.new(**names)
        [angles.up, angles.along, angles.out, angles.ratio].each { |name| ensure_var(name) }
        declare_viewer_table(angles.table, IR::ViewerViews::ARCTANGENTS)
        declare_viewer_routine(angles.routine, angles.statements)
        angles
      end
    end

    # A table of words a viewer's sums read, at the top of the program. Returns its name.
    private def declare_viewer_table(name, values)
      (@table_values ||= {})[name] = values
      table = Build.table(name, values, width: :word, signed: true)
      @program.add_child(table)
      @pinned_declarations << table
      name
    end

    # The variables a viewer's sums work in or keep, each 0 as the game starts. An internal hook
    # like #field_scratch_var, not a DSL verb.
    def declare_viewer_variables(names)
      names.each { |name| ensure_var(name) }
    end

    # A {Condition} enters this "pending" set when it's built (Condition#initialize)
    # and leaves it when it's used (see #consume_condition). It's bookkeeping for
    # one guardrail only, never part of the program.
    def track_condition(condition)
      @pending_conditions << condition
    end

    # A {Condition} was used — branched on, or folded into another via
    # `&` / `|` — so peel it back out of the pending set.
    def consume_condition(condition)
      @pending_conditions.delete(condition)
    end

    # Every EXPRESSION Value built during this build — a number worked out, as opposed to
    # a handle naming a place that keeps one (see Value#handle?). Bookkeeping for one
    # guardrail only, never part of the program.
    #
    # There is no matching "consume" the way a Condition has one, and that is the whole
    # trick: an expression that gets used is written into another node, and a node wired
    # into the tree carries a parent. So the tree itself records what was used, and the
    # leftovers are the ones whose node never found a home.
    def track_expression(value)
      (@untracked_expressions.last || @expressions) << value
    end

    def forget_expression(value)
      # A value used is nearly always one built a moment ago, so it is looked for from the end of the list.
      @untracked_expressions.reverse_each do |built|
        index = built.rindex { |each_value| each_value.equal?(value) }
        next if index.nil?

        built.delete_at(index)
        return
      end
      return if @forgotten_expressions.key?(value)

      @forgotten_log << value
      @forgotten_expressions[value] = true
    end

    # How long the logs of expressions built and forgotten are, for #truncate_expression_logs.
    ExpressionLogLengths = Data.define(:built, :forgotten)

    def expression_log_lengths = ExpressionLogLengths.new(@expressions.size, @forgotten_log.size)

    # Takes back the expressions built and forgotten after +lengths+ (#expression_log_lengths),
    # with no copy of either log: each only grows, so what was added since is the tail.
    def truncate_expression_logs(lengths)
      @expressions.slice!(lengths.built..)
      @forgotten_log.slice!(lengths.forgotten..).each { |value| @forgotten_expressions.delete(value) }
    end

    # Runs the block, then forgets every expression it built. For a block of the game's that the
    # build calls once on stand-ins, only to read what it gives (the key of `sort_by!`, the
    # comparison of a Struct's `<=>`): what it works out is read and then left out of the program
    # on purpose, so it is not a number the author threw away.
    def with_expressions_untracked
      # What the block builds is kept in a list of its own, which is dropped, so nothing is looked up in
      # the expressions built before it (a big game has many).
      @untracked_expressions.push([])
      yield
    ensure
      @untracked_expressions.pop
    end

    # The expressions built during this build, for the orphaned-expression guardrail.
    def expressions
      @expressions.reject { |value| @forgotten_expressions.key?(value) }
    end

    # Records +condition+, a test the game's code walked on a line of its own, whose answer is
    # dropped.
    def note_test_thrown_away(condition) = @tests_thrown_away << condition # :nodoc:

    # The tests the walked code threw away (#note_test_thrown_away).
    def tests_thrown_away = @tests_thrown_away.dup.freeze # :nodoc:

    # The Conditions still pending at build's end: built but never used. Each did
    # nothing, which almost always means it was handed to a native `if` (a Condition
    # is truthy to Ruby, so the `if` body ran unconditionally and the comparison was
    # silently ignored). The orphaned-Condition guardrail reports these.
    def pending_conditions
      @pending_conditions
    end

    # Stops a game not on the compiler whose call of a library verb made a test nothing
    # branched on. The verb's file is written as game code, which only the compiler reads:
    # run as plain Ruby, Ruby takes the test in its `if` as true, so
    # `angle += 360 if angle < 0` would add 360 every time.
    def refuse_library_tests_taken_as_true!
      pending = @pending_conditions.find(&:library_verb)
      return unless pending

      where = pending.source
      place = where ? "#{Messages::AuthorSource.file_and_line(where)}: " : ""
      verb = pending.library_verb
      raise BuildError, "#{place}`#{verb}` does not work in a game block that is not compiled. " \
                        "There, Ruby takes each test in `#{verb}` as true, so the answer is wrong. " \
                        "To fix this, call `#{verb}` from the code of a `VBlank.game` block."
    end

    # The hook behind Branch#else: gather the else block's statements
    # into an `else` node and attach it to the if node Condition#record_branch produced.
    def record_else(if_node, &block)
      else_node = Build.else_
      @container_stack.push(else_node)
      # The other side of the same test: what is declared here is shown when the `if`'s
      # condition is false. A copy of that condition, because a node belongs to one place
      # in the tree and this one already belongs to the `if`.
      @shown_while.push(Build.binop(:==, if_node.cond.copy, Build.int(0)))
      begin
        run_block(&block)
      ensure
        @shown_while.pop
        @container_stack.pop
      end
      if_node.else = else_node
    end

    # #record_conditional and #record_else with no block: normal Ruby's `if` keeps its sides
    # where they were written, so a side is opened, run, and closed. Each
    # open goes with one #close_branch.
    def open_branch(cond_node)
      if_node = Build.if_(cond_node)
      record(if_node)
      open_container(if_node, if_node.cond)
      if_node
    end

    def open_other_branch(if_node)
      if_node.else = Build.else_
      open_container(if_node.else, Build.binop(:==, if_node.cond.copy, Build.int(0)))
    end

    def close_branch
      @shown_while.pop
      @container_stack.pop
    end

    # A `break` (+word+ :break) or `next` in a loop the game runs, recorded as
    # the jump out of the innermost loop being recorded, or to its next round.
    def record_loop_jump(word) = record(word == :break ? Build.break_repeat : Build.next_repeat) # :nodoc:

    def take_back_branch(if_node)
      @container_stack.last.children.delete_at(-1) if @container_stack.last.children.last.equal?(if_node)
    end

    # Where the statement just recorded stands, to hand to #take_back_statement.
    def last_statement_place = [@container_stack.last, @container_stack.last.children.last]

    def take_back_statement(container, statement)
      container.children.delete_if { |each_statement| each_statement.equal?(statement) }
    end

    # Where the next statement will be recorded, for #take_statements_since: the open container
    # and the statement last recorded in it (nil for none), so a statement taken back before it
    # cannot move the place. +serial+ numbers the marks in the order they are made, so that of two
    # marks at one place the earlier is known; a mark made by hand for a place already past has 0.
    StatementMark = Data.define(:container, :last, :serial) do
      def initialize(container:, last:, serial: 0) = super
    end

    # The absolute path of +file+, worked out once a build: the walk asks it for every call it
    # walks, and the file system is asked each time otherwise. Kept on the builder, so each
    # build has its own.
    def expanded_path(file) = @expanded_paths[file] ||= File.expand_path(file)

    def statement_mark
      StatementMark.new(container: @container_stack.last, last: @container_stack.last.children.last, serial: (@statement_marks += 1))
    end

    # Has anything been recorded since +mark+, where it was made? Nothing is taken.
    def recorded_since?(mark)
      !mark.container.equal?(@container_stack.last) || !mark.container.children.last.equal?(mark.last)
    end

    # Where +mark+'s statement is in +children+ (-1 for a mark made before any), or nil where it is not there. The statements
    # a mark is read for are the last few of a container, so the search starts from the end: a container of thousands of
    # statements read at each of thousands of marks is not walked from its start each time.
    def index_of_mark(children, mark)
      mark.last ? children.rindex { |statement| statement.equal?(mark.last) } : -1
    end
    private :index_of_mark

    # The statements recorded since +mark+, taken out of where they were recorded and handed back.
    # A copy of a value taken before +mark+ was made is none of them (#copied_for_earlier?): it
    # belongs before the place, and stays.
    def take_statements_since(mark)
      children = mark.container.children
      start = index_of_mark(children, mark)
      unless mark.container.equal?(@container_stack.last) && start
        raise IR::InvariantError, "statements were taken from a place that is no longer where the builder records"
      end

      taken = children.slice!((start + 1)..)
      return taken if @placed_at_marks.empty?

      staying, taken = taken.partition { |statement| copied_for_earlier?(statement, mark) }
      children.concat(staying)
      taken
    end

    # Is +statement+ a copy #record_at put where an earlier value was taken, before +mark+ was made?
    # Both may be at one place, where nothing was recorded between them, and the copy still belongs
    # before +mark+: a walk that moves what followed +mark+ into a loop or a routine, or takes it
    # back, leaves the copy. The value's holder reads that copy from then on and makes no other, so
    # a copy that went with the statements would be read and never set.
    def copied_for_earlier?(statement, mark)
      at = @placed_at_marks[statement]
      !at.nil? && at.serial < mark.serial
    end

    # How many places the builder is recording into, one inside another (a branch, a loop, a routine), and the way back to
    # that many after a walk of a verb's block stopped part way (RubyCompiler::Loops#verb_with_block).
    def container_depth = @container_stack.size # :nodoc:

    # The name of the routine being recorded into, or nil outside every one.
    def recording_routine_name = @container_stack.reverse_each.find { |node| node.kind == :func }&.name # :nodoc:

    # Stops recording into the places opened since the builder was recording into +depth+ of them.
    def close_containers_to(depth) # :nodoc:
      @container_stack.pop while @container_stack.size > depth
    end

    # The statements recorded since +mark+, taken out as #take_statements_since takes them, but for
    # those #record_at put at +mark+ itself, which belong before it and stay (a round of
    # `loop do` taken back, whose field copies were placed where the field was given).
    def take_round_since(mark) # :nodoc:
      placed, round = take_statements_since(mark).partition do |statement|
        at = @placed_at_marks[statement]
        at && at.container.equal?(mark.container) && at.last.equal?(mark.last)
      end
      mark.container.children.push(*placed)
      round
    end

    # Takes what +nodes+, lines taken back, read after they ran off what #read_later? answers.
    def forget_later_readers(nodes)
      return unless @later_readers && nodes.count { |node| @later_readers.delete(node) }.positive?

      @later_read_names = @later_readers.each_value.with_object(Set.new) { |names, read| read.merge(names) }
    end

    # Takes the sprites that +statements+ declare off the lists each frame draws from, for
    # statements taken out of the program.
    def forget_sprite_objects_in(statements) # :nodoc:
      declared = statements.flat_map { |statement| statement.walk.to_a }
      gone = declared.select { |node| node.kind == :object }.map(&:name)
      return if gone.empty?

      @sprite_objects -= gone
      @hud_objects -= gone
    end

    # How many variables the build has named so far, for #forget_unnamed_variables_since.
    def variables_named = @variables.size # :nodoc:

    # The variables the build made for itself (`__...`) since it had named +count+, that no statement
    # names now: those of statements taken back (#take_round_since), which take no memory and are
    # not reported.
    def forget_unnamed_variables_since(count) # :nodoc:
      made = @variables.to_a.drop(count).select { |name| name.start_with?("__") }
      return if made.empty?

      named = Set.new
      @program.walk { |node| node.named_operands.each { |_field, held| named.merge(Array(held).flatten.grep(Symbol)) } }
      (made - named.to_a).each do |name|
        @hidden_variable_notes.reject! { |note| note.name == name }
        forget_variable_name(name)
        @unique_names.delete(name)
        @fraction_vars.delete(name)
      end
    end

    def recording_earlier? = @ruby_compiler_copies_set_earlier.to_i.positive? # :nodoc:

    # Records what the block records at +mark+, an earlier place, rather than where the builder
    # records now: just after the statement +mark+ names, in its container, however much was
    # recorded there since. Returns what the block returns.
    #
    # Must not lend a variable to a copy made inside the block (RubyCompiler::PerFrameVerbs#local_copy_for): the copy
    # is set at the earlier place and read after the calls recorded since, and one of those calls may have used a variable
    # it would be lent.
    def record_at(mark) # :nodoc:
      now = statement_mark
      @ruby_compiler_copies_set_earlier = @ruby_compiler_copies_set_earlier.to_i + 1
      begin
        answer = yield
      ensure
        @ruby_compiler_copies_set_earlier -= 1
      end
      made = take_statements_since(now)
      children = mark.container.children
      start = mark.last ? children.index { |statement| statement.equal?(mark.last) } : -1
      # The statement the mark names may have moved into a routine made of a call's code
      # (RubyCompiler::PerFrameVerbs#hoist_into_routine): the place is then after it, in the routine.
      if start.nil? && mark.last&.parent
        children = mark.last.parent.children
        start = children.index { |statement| statement.equal?(mark.last) }
      end
      if start.nil? && !statement_now(mark.last).equal?(mark.last)
        standing = statement_now(mark.last)
        children = standing.parent.children
        start = children.index { |statement| statement.equal?(standing) }
      end
      raise IR::InvariantError, "statements were put back at a place that is no longer recorded" unless start

      children.insert(start + 1, *made)
      made.each { |statement| @placed_at_marks[statement] = mark }
      answer
    end

    # +gone+ left the tree and +standing+ is in its place, so a mark made after +gone+ is after that.
    def note_statement_replaced(gone, standing) # :nodoc:
      @replaced_statements.delete(standing)
      @replaced_statements[gone] = standing
    end

    # +statement+, or the one in its place now.
    def statement_now(statement) # :nodoc:
      statement = @replaced_statements[statement] while @replaced_statements.key?(statement)
      statement
    end

    # A `repeat` with a stop test, likewise opened and closed rather than given a block.
    #
    # +test_statements+ are what working the test out recorded: a read's check of its place, the
    # answer of `a && b` whose right side does something, kept in a variable. The test reads what
    # they leave, so they must run again on every round, before the test is asked. Such a loop is
    #
    #   stopped = 0
    #   repeat most_passes, stop_when: stopped
    #     <test_statements>
    #     if <stop_node> then stopped = 1 else <body> end
    #
    # and the body goes in the `else`. A loop whose test records nothing is the plain repeat.
    def open_repeat(most_passes, stop_node, test_statements: [])
      @repeat_seq += 1
      index = :"__repeat_#{@repeat_seq}"
      ensure_var(index)
      @unique_names << index
      return open_repeat_rerunning_test_statements(most_passes, index, stop_node, test_statements) unless test_statements.empty?

      push_open_repeat(Build.repeat(DSL::Value.node_for(most_passes), index, stop_when: inline_held_expressions(stop_node)))
    end

    def close_repeat
      @game_whiles -= 1
      @open_repeat_container_counts.pop.times { @container_stack.pop }
    end

    # Is what is recorded now a statement straight in a game_loop's body or a scene's, which runs
    # once a pass? Asked by #wait_vblank. A scene is also a func a `case` in the loop picks. A round
    # of a loop written out there is one of several, so it is no such statement.
    def recording_pass_body?
      container = @container_stack.last
      return false if @written_out_rounds.any? { |round| round.equal?(container) }
      return true if container.kind == :loop

      container.kind == :func && container.name == @building_routine &&
        (!@building_scene.nil? || !!@scene_routines&.key?(@building_routine))
    end
    private :recording_pass_body?

    # Runs the block, one round of a loop that the plain Ruby compiler goes round while building.
    # Its rounds stand one after another where the loop is written, with no loop around them. A
    # wait in one is kept as in a loop the game runs. +game_while+ is true for a round of a
    # `while`, `until` or `loop`, whose waits a timer's handler keeps too.
    def writing_out_round(game_while: false) # :nodoc:
      @written_out_rounds.push(@container_stack.last)
      @game_whiles += 1 if game_while
      yield
    ensure
      @game_whiles -= 1 if game_while
      @written_out_rounds.pop
    end

    # Is what is recorded now inside a timer's `on_tick` block? Asked by #wait_vblank.
    def recording_tick_handler? = @container_stack.any? { |node| node.kind == :on_timer }
    private :recording_tick_handler?

    # A variable of its own for a number the author never named: a value picked between two,
    # or a number kept. Nothing reads it before something has set it. +why+
    # is which line of Diagnostics::HiddenVariables tells the author about it. +like+ is a Value or
    # a Ruby Float to take the kind of number from: holding a fraction, it gives the same bits.
    def hidden_variable(why, like: nil)
      @hidden_variables += 1
      name = :"#{Build::KEPT_VARIABLE_PREFIX}#{@hidden_variables}"
      ensure_var(name)
      @unique_names << name
      bits = like.is_a?(Float) ? DSL::Fraction.bits_of(like) : (like.fraction_bits if like&.fraction?)
      @fraction_vars[name] = bits if bits
      # A copy of a value that holds names holds the same names, numbered alike, so it compares with a Symbol as the value does.
      @name_vars[name] = like.names if like.respond_to?(:names) && like.names
      @hidden_variable_notes << HiddenVariableNote.new(name:, source: Messages::AuthorSource.author_source, why:)
      value_handle_for(name)
    end

    # A hidden byte named +name+, or a free name like it, that is 1 until a line of the game's sets
    # it 0 (RubyCompiler::UnmadeHandles). `start_over` leaves it alone: it is no variable of the
    # part being built. An internal hook, not a verb.
    def hidden_nil_flag(name)
      free = reserve_free_variable_name(name)
      ensure_var(free)
      keep_narrow(free, :byte, 1)
      at_boot(Build.set(free, 1))
      note_hidden_variable(free, :truth)
      value_handle_for(free)
    end

    # A hidden variable for a number one step stores and reads back before it ends, one for each
    # +why+ in the routine being recorded (outside every routine, the outermost body being recorded,
    # #recorded_routine_body), however many of its steps keep one (DSL::Value#step_copy). A step that
    # stores it reaches no other such step before its last read, so the steps of one routine can
    # share it, and a routine with hundreds of them keeps one word, not hundreds.
    #
    # Shared wider than the routine it would not be safe. A timer's handler runs whenever the timer
    # ticks: on the Advance from the timer's interrupt, which stops the game between any two
    # instructions (GBA::FrameBoundaryCalls). A step written in a handler could then store over a
    # number that a step of the routine it stopped had not read yet. A bend's steps are worked out
    # where the game wrote no call too, as the game wakes from a wait on the Advance, and a console
    # may work them out as the screen draws each row. So a step inside a handler or a bend keeps its
    # number apart from the routine it is written in, one for each handler and each bend. A routine
    # that a handler calls is no worse off than with a variable for each step: stopped part way
    # through one of its steps and run again by the handler, it would write over that step's own
    # variable too.
    def step_variable(why)
      name = ((@step_variables[recording_owner] ||= {})[why] ||= hidden_variable(why).name)
      value_handle_for(name)
    end

    # The variables that #step_variable and #object_step_variable made. A step stores a number in
    # one and reads it back before it ends, so a write to one is no change to the game.
    def step_variable_names = @step_variables.values.flat_map(&:values) + object_step_variable_names

    # The body being recorded that a variable shared among its steps belongs to: the handler or bend
    # inside, else the routine, else the outermost body (see #step_variable).
    def recording_owner
      @container_stack.reverse_each.find { |node| UNCALLED_BODY_KINDS.include?(node.kind) } ||
        @container_stack[1] || @container_stack.first
    end

    # The bodies that run where the game wrote no call: a timer's handler and a bend's steps.
    UNCALLED_BODY_KINDS = %i[on_timer scroll_rows].freeze

    # Variable +name+ holds the value node +node+, set where it is written, so the text of a
    # program does not repeat the expression wherever its answer is used
    # (Original::Packing::BlockKitInternals holds a read's place this way). A loop's test must
    # still work the expression out afresh each time round, as it did written inline: the variable
    # is set once, before the loop, while a test is asked again on every round. So a loop's test
    # reads the expression in place of the variable (#inline_held_expressions). Public for
    # BlockKitInternals#emit_held_place, which holds those places.
    def register_held_expression(name, node) = @held_expressions[name] = node

    # The value the block gives back, with the statements recorded while working it out kept as
    # what that value needs run before each time it is read: a read of the copy's check of its place
    # against the copy's end, and the store of a held place (#register_held_expression). A loop's
    # test given as an argument (`repeat n, stop_when: copy.byte(at) == 0`) is worked out before
    # the loop is opened, so those statements are recorded before it, and would run once; #repeat
    # moves them into the loop, to run on every round before the test is asked
    # (#take_trailing_test_statements). Public for Original::Packing::BlockKitInternals, whose
    # reads of the copy are such values.
    def register_statements_for_value
      mark = statement_mark
      value = yield
      if value.is_a?(DSL::Value) && mark.container.equal?(@container_stack.last)
        children = mark.container.children
        start = index_of_mark(children, mark)
        recorded = start ? children[(start + 1)..] : []
        @value_statements[value.node] = recorded unless recorded.empty?
      end
      value
    end

    # +statements+ (recorded in the open container) are also what +test+, a loop's test worked out before the loop,
    # needs run before each time it is asked, besides what #register_statements_for_value noted for it: #repeat moves
    # them into the loop, with what they need in turn. The plain Ruby compiler notes the copy it keeps of a read made
    # before another read's check (RubyCompiler::Walk#loop_test).
    def note_test_statements(test, statements)
      node = test.node if test.is_a?(DSL::Condition) || test.is_a?(DSL::Value)
      return if node.nil? || statements.empty?

      @value_statements[node] = [*@value_statements.fetch(node, []), *statements].uniq(&:object_id)
    end

    # +name+, or the first of name_2, name_3... that no variable has. A big game takes thousands of
    # names under one, so the search starts at the number it last found for +name+: every number
    # below it is taken, until a variable is forgotten (#forget_variable_name).
    def free_variable_name(name)
      return name unless @variables.include?(name)

      number = @free_name_numbers.fetch(name, 2)
      number += 1 while @variables.include?(:"#{name}_#{number}")
      @free_name_numbers[name] = number
      :"#{name}_#{number}"
    end

    # Takes +name+ out of the variables, which frees it and those below the numbers
    # #free_variable_name kept.
    def forget_variable_name(name)
      @free_name_numbers.clear
      @variables.delete(name)
    end

    # #free_variable_name, for a variable about to be made under it: the name is one of
    # #unique_names from now on.
    def reserve_free_variable_name(name) = free_variable_name(name).tap { |free| @unique_names << free }

    # The variable names this build made unique, by a counter (a `repeat`'s index, a hidden copy, an
    # approach's step) or by taking a free name (#reserve_free_variable_name: a plain-Ruby local's
    # variable, an object's instance variable's). Another build of other code makes the same names
    # for variables of its own, so two builds that each made a name never mean one variable by it:
    # built together, the second would have been given another. Original::UnpackingParts asks, for
    # a part of an unpacking built alone.
    attr_reader :unique_names

    # Has a `var` line made +name+ already? The compiler asks, for a line that makes a variable
    # and is reached a second time.
    def variable_declared?(name) = @var_declarations.key?(name)

    # A local of plain Ruby that a game variable keeps: the variable's name, and the number the
    # local's first line started it at, which is the variable's start at power-on.
    PlainLocal = Data.define(:variable_name, :start)

    # The game variable for the local +name+ of +source+, one game block or game file.
    # As in Ruby, a local is its own whatever other
    # sources call theirs: the first source to use a name gets it, and each other takes name_2 and
    # on. The line that makes the variable can run again, in a method called twice or a loop
    # written out, with another start. The variable keeps the first as its power-on number, and
    # the line sets it to the other where it runs.
    def plain_local_variable(source, name, start)
      local = (@plain_locals[[source, name]] ||= PlainLocal.new(variable_name: reserve_free_variable_name(name), start: start))
      var(local.variable_name, local.start)
    end

    # Has the line of +source+ that makes the local +name+'s variable run already?
    def plain_local_made?(source, name) = @plain_locals.key?([source, name])

    # What the build added for the author that the author never wrote, for `rom.profile`.
    def hidden_variable_notes = @hidden_variable_notes

    # The variable that counts the items an Enumerator of setup has given a game's `next` so far,
    # one for each Enumerator (by identity), or nil before one is kept.
    # Plain Ruby game code only (RubyCompiler::Loops#enumerator_next).
    def enumerator_position(enumerator) = (@enumerator_positions ||= {}.compare_by_identity)[enumerator]

    # Notes +pairs+, the Array an `each_with_index` with no block gave for an Array the game wrote,
    # as that Enumerator: Ruby's `next` is asked of it where the walk holds the Array of pairs.
    # Plain Ruby game code only (RubyCompiler::Walk#apply_to_values).
    # The statement the walk was at is kept (#paired_enumeration_mark), so the first `next` can
    # set the place back to 0 there: a new Enumerator is made on each pass that reaches the line.
    def note_paired_enumeration(pairs, mark) = (@paired_enumerations ||= {}.compare_by_identity)[pairs] = mark

    # Is +array+ one noted by #note_paired_enumeration?
    def paired_enumeration?(array) = @paired_enumerations ? @paired_enumerations.key?(array) : false

    # Where the walk was when +array+ was noted by #note_paired_enumeration.
    def paired_enumeration_mark(array) = @paired_enumerations&.fetch(array, nil)

    # Keeps +variable+ as the one that counts +enumerator+'s items (#enumerator_position).
    def note_enumerator_position(enumerator, variable) = (@enumerator_positions ||= {}.compare_by_identity)[enumerator] = variable

    # Lists the variable +name+, made beside a place for the game, as a hidden variable of kind
    # +why+ (Diagnostics::HiddenVariables::WORDS) at the line being built. An internal hook.
    def note_hidden_variable(name, why, source: nil, bytes: nil)
      source ||= Messages::AuthorSource.author_source
      @hidden_variable_notes << HiddenVariableNote.new(name:, source:, why:, bytes:)
    end

    # The hidden variable +name+ holds the number of the plain local +local+ (Value#owner_name=),
    # for Cartridge::Game#copies_that_differed to name it.
    def record_hidden_variable_local(name, local)
      at = @hidden_variable_notes.rindex { |note| note.name == name } or return # made just before, so near the end
      @hidden_variable_notes[at] = @hidden_variable_notes[at].with(local: local)
    end

    # Game code gave a new number to +name+, which held the game +variable+ it was handed, so the
    # variable stayed as it was. One warning for each
    # line, however many items a `each` around it recorded it for.
    def record_handed_name_write(name, variable, source: Messages::AuthorSource.author_source)
      return if @handed_name_writes.any? { |write| write.name == name && write.source == source }

      @handed_name_writes << HandedNameWrite.new(name:, variable:, source:)
    end

    # The lines #record_handed_name_write kept, for the warning.
    attr_reader :handed_name_writes

    # The place ("hero.rb:42") of the line the compiler is walking, or nil while no line is walked
    # (RubyCompiler::PerFrameVerbs#at_source sets it). Messages::AuthorSource asks, since the walk's Ruby
    # stack holds no frame of the author's file and reading it finds nothing.
    attr_reader :walked_source

    # A line outside game code kept a button's answer in +local+ for game code to read
    # (DSL::Value#record_kept_button). One warning for each line.
    def record_kept_button(local, source: Messages::AuthorSource.author_source)
      return if @kept_buttons.any? { |kept| kept.source == source && kept.local == local }

      @kept_buttons << KeptButton.new(local:, source:)
    end

    # The lines #record_kept_button kept, for the warning.
    attr_reader :kept_buttons

    # The names normal Ruby made variables of with no `var` line.
    attr_reader :variables_with_no_var_line

    def note_variable_with_no_var_line(name) = @variables_with_no_var_line << name

    def variable_with_no_var_line?(name) = @variables_with_no_var_line.include?(name)

    # An unsaved variable: scratch a part named with `game_variables ..., saved: false`, which a
    # save never keeps. `saves_keep_everything` passes it over, and a `save_data` record keeping
    # it is refused.
    def note_unsaved_variable(name) = @unsaved_variables << name

    def unsaved_variable?(name) = @unsaved_variables.include?(name)

    # The compiler made +flag+, a variable that is 1 where the number +number+ holds nil.
    def note_nil_flag(flag, number) = @nil_flag_numbers[flag] = number

    # The variables that say a number is nil, by name. Each is only ever written 0, 1 or what
    # another of them holds, so a pass that puts two variables in one keeps them from any other.
    def nil_flags = @nil_flag_numbers.keys

    def nil_flag?(name) = @nil_flag_numbers.key?(name)

    # Is +name+ a variable the compiler made beside a number marked `saved: false`, that says
    # whether the number is nil? A game's own variable with a like name is not.
    def unsaved_nil_flag?(name) = @nil_flag_numbers.key?(name) && unsaved_variable?(@nil_flag_numbers.fetch(name))

    # The file and line that made a variable the plain Ruby compiler named by its line (a Hash a
    # literal made), so a message that names the variable says where it came from.
    def note_made_variable_source(name, source) = (@made_variable_sources ||= {})[name] = source

    def made_variable_source(name) = @made_variable_sources&.fetch(name, nil)

    # A hidden variable that keeps the number a Struct's field was given
    #, noted so that #drop_unneeded_field_copies
    # can leave it out once the whole game is known.
    def field_copy_variable(like:)
      hidden_variable(:field, like: like).tap { |copy| (@field_copies ||= []) << copy.name }
    end

    # A hidden variable that keeps the number a method of the game's was given, on the plain Ruby
    # compiler (RubyCompiler::Methods#parameter), noted as a field copy is: left out where the
    # method reads it before the number it copied can change.
    def parameter_copy_variable(like:)
      hidden_variable(:parameter, like: like).tap { |copy| (@field_copies ||= []) << copy.name }
    end

    # Notes that the parameter copy +name+ holds a number proved even, which it is given once
    # and the method never changes: a column read from it is a pair of pixels (IR::Parity).
    def note_even_copy(name) = (@even_copies ||= Set.new) << name

    # The parameter copies noted even, for IR::Parity.even?.
    def even_copies = @even_copies ||= Set.new

    # A hidden variable that keeps the number a local of game code was given, on the plain Ruby
    # compiler (RubyCompiler::Kinds::Variable.made), noted as a parameter's copy is: left out where it
    # is written once and read before the number it copied can change.
    def local_copy_variable(like:)
      hidden_variable(:copy, like: like).tap { |copy| (@field_copies ||= []) << copy.name }
    end

    # `x = rand(0..4)` draws into a hidden variable and copies it to x. Where nothing else reads
    # the hidden variable and x is a whole number a word wide, the draw goes into x and the copy
    # is left out (IR::UnneededCopies.draw_into_copies!), as `roll :x, 0..4` writes it.
    def draw_random_numbers_into_copies
      draws = @variables.select { |name| name.to_s.start_with?("__rand_") }
      return if draws.empty?

      # A timer's handler or a bend runs between any two lines: it must not see a half-drawn number.
      outside = IR::UnneededCopies.names_outside_main_flow(@program)
      return if outside.nil?

      gone = IR::UnneededCopies.draw_into_copies!(@program, draws) do |to|
        (@kept_widths[to].nil? || @kept_widths[to] == :word) && !@fraction_vars.include?(to) &&
          !outside.include?(to)
      end
      forget_dropped_variables(gone)
    end

    # A variable a local of game code, or another place a walk of game code makes, is kept in, on the
    # plain Ruby compiler (RubyCompiler::Kinds::Variable.made): noted so that #drop_unread_pass_locals
    # can leave it out where nothing reads it. Nothing outside the pass names one.
    def note_pass_local(name) = (@pass_locals ||= []) << name

    # Was +name+ noted by #note_pass_local? The compiler asks before it warns of a line that
    # leaves a variable as it was.
    def pass_local_noted?(name) = @pass_locals&.include?(name)

    # The pass local +name+ stays even where nothing reads it: a changing word
    # (`write_value`, or one ending in `!`) was asked of it, and RubyCompiler::VarCopies reads the
    # finished program's sets of it to refuse a change Ruby would make elsewhere.
    def keep_pass_local(name) = (@kept_pass_locals ||= Set.new) << name

    # The noted pass locals, kept to what a local of game code needs (IR::UnneededCopies), each its sets
    # with it:
    #
    # - its start before the game starts goes, since the walk writes a pass local where it makes it, so
    #   nothing reads the start;
    # - a number it is given that a later line gives another before anything reads it goes;
    # - one given a number once and read only before that number can change is left out, its reads
    #   working the number out, as a local by hand is;
    # - one that nothing reads is left out: a local set on a side of a test is a variable for the lines
    #   after the side, which may never read it.
    def drop_unread_pass_locals
      return if @pass_locals.nil?

      candidates = @kept_pass_locals ? @pass_locals.reject { |name| @kept_pass_locals.include?(name) } : @pass_locals
      drop_pass_local_starts(candidates)
      IR::UnneededCopies.drop_overwritten!(@program, candidates)
      outside = IR::UnneededCopies.names_outside_main_flow(@program)
      dropped = IR::UnneededCopies.drop_each!(@program, candidates, outside, lists_read_surely: true)
      forget_dropped_variables(dropped)
      forget_dropped_variables(IR::UnneededCopies.drop_unread!(@program, candidates))
    end

    # Checks of an Array's size that the lines before them have answered, left out (IR::KnownSizes). The plain Ruby compiler
    # makes them, and turns this on where its shortcut is.
    def drop_checks_known_to_pass = nil

    # Is the game built again from the start whatever comes of this build? The plain Ruby compiler
    # builds a game until a build finds nothing new, and says.
    def built_again? = false

    # The starts of variables that only a walk taken back declared, left out. The plain Ruby
    # compiler takes walks back, and does this.
    def drop_starts_taken_back = nil

    # Copies of a method's routine that differ only in numbers, made one (IR::CopiedRoutines). The
    # plain Ruby compiler makes such copies, and does this.
    def merge_copied_routines = nil

    # The plain Ruby compiler reads here, before #shape_program, what the next build of a game
    # learns of the routines setup calls (SetupWrites).
    def read_setup_call_routines = nil

    # Did #merge_copied_routines make any one?
    def copied_routines_merged? = false

    # Whether copies of routines may share a variable with another routine's (IR::SharedSlots). A program built in
    # parts (a data pack's unpacking) turns it off: a part must be the same text built alone as built with the others,
    # which another part's routines would change.
    attr_writer :share_slots_across_routines

    def share_slots_across_routines = @share_slots_across_routines != false

    # Whether this builder makes a data pack's unpacking. data_packs.rb turns
    # share_slots_across_routines off on that builder alone, so it is how the unpacking's builder
    # is told from a game's.
    def unpacking_builder? = !share_slots_across_routines

    # The number a data pack's part in pieces is handed as its piece (Builder::DataPacks), or nil.
    # The routine's code hands it on as it is (a method's parameter, a field of the part), since a
    # slot's `piece(number)` asks for this very value and refuses a copy of it.
    attr_accessor :unpacking_piece

    # The name of the release a data pack's unpacking is built for (a String), handed to every part.
    # It is one name for the whole build, so a field that holds it is kept as it is until a line
    # sets another.
    attr_accessor :unpacking_release_name

    # A routine that can call itself keeps its own numbers across each call that comes back to it
    # (IR::SelfCalls).
    private def keep_numbers_across_self_calls
      IR::SelfCalls.new(@program, own: numbers_of_a_call, made: made_in_play, moved_out: routines_moved_out,
                                  new_variable: -> { hidden_variable(:copy).node.name }, each_call: variables_of_each_call, methods: routines_of_methods,
                                  walk_order: routines_in_walk_order,
                                  subject: ->(name) { routine_words(name) }, error: BuildError).apply!
    end

    # The routines the plain Ruby compiler walked, in the order their walks started
    # (IR::SelfCalls). A game built by hand has walked none.
    def routines_in_walk_order = []

    # The Arrays and Hashes that game code makes as it plays (IR::SelfCalls::MadeInPlay). A game
    # built by hand makes none.
    def made_in_play = []

    # The routines that hold part of the code of whatever calls them (RubyCompiler::PerFrameVerbs
    # #hoist_into_routine). A game built by hand has none.
    def routines_moved_out = []

    # The variables that calls of routines hand numbers in. A game built by hand has none.
    def variables_between_calls = []

    # The variables the plain Ruby compiler made that each call of a method has to have for itself
    # (RubyCompiler::PerFrameVerbs#variables_of_each_call). A game built by hand has none.
    def variables_of_each_call = []

    # The routines the plain Ruby compiler made of methods that call themselves. A game built by
    # hand has none.
    def routines_of_methods = []

    # What each hidden variable is for that keeps its number from one pass to the next, or from one
    # step of a scene to another. Every other is set before it is read (#hidden_variable).
    LASTING_HIDDEN_VARIABLES = %i[part_started scene_up scene_ran].freeze

    # The variables that each call of a method has for itself. What a `once` keeps is made as a
    # local is, and is not one: it lasts.
    private def numbers_of_a_call
      lasting = @hidden_variable_notes.select { |note| LASTING_HIDDEN_VARIABLES.include?(note.why) }.map(&:name)
      (temporaries_of_the_build | locals_of_game_code) - lasting - kept_by_once - variables_between_calls
    end

    # The variables the build made to hold a number part way through a method: no line of the
    # game can name one, so a routine's own may be another's once the two are one routine.
    private def temporaries_of_the_build
      made = @variables.select { |name| name.start_with?(IR::Build::KEPT_VARIABLE_PREFIX, "__repeat_") }
      [*@pass_locals, *@field_copies, *made].uniq - @kept_pass_locals.to_a
    end

    # The copies and the locals the plain Ruby compiler kept that are never alive together, given
    # one variable between them (IR::SharedSlots), the variables given up forgotten. Copies the
    # console keeps in different widths stay apart: a small number that shared with a large one
    # would be kept, and worked with, in as many bytes.
    def share_pass_local_slots
      kept = [*@pass_locals, *@field_copies].uniq.select { |name| @variables.include?(name) }
      kept -= @kept_pass_locals.to_a if @kept_pass_locals
      kept -= IR::LaterReads.of(@program).to_a
      return if kept.empty?

      outside = IR::UnneededCopies.names_outside_main_flow(@program)
      # A data pack's unpacking runs on the computer that builds the game, which keeps none narrow.
      # The masks of `width: :unsigned_half` lists are added after this (#finalize_unsigned_halves).
      proven = unpacking_builder? ? {} : Console.for(@console.name).proven_widths(@program, masked_lists: unsigned_half_lists)
      sides_of_calls(kept).each do |side|
        dropped = IR::SharedSlots.share!(@program, side, outside,
                                         across_routines: share_slots_across_routines, narrow: proven.keys.to_set) do |name|
          [@fraction_vars[name], @kept_widths[name], proven[name], nil_flag?(name)]
        end
        forget_dropped_variables(dropped)
      end
    end

    # +names+ parted by the routines each belongs to, of those that can call themselves. A
    # routine's numbers are saved where it is entered again (IR::SelfCalls), so two of different
    # routines are never given one variable.
    private def sides_of_calls(names)
      owners = IR::SelfCalls.owners(@program, walk_order: routines_in_walk_order, moved_out: routines_moved_out)
      names.group_by { |name| owners.fetch(name, []) }.values
    end

    # The sets before the game starts of +names+, pass locals, taken out of the program.
    def drop_pass_local_starts(names)
      wanted = names.to_set
      starts = @boot_inits.select { |node| node.kind == :set && wanted.include?(node.var) }
      return if starts.empty?

      @program.children.delete_if { |child| starts.any? { |start| start.equal?(child) } }
      @boot_inits.reject! { |node| starts.any? { |start| start.equal?(node) } }
    end

    # Each field copy whose number cannot change before its reads is left out, its reads given the
    # working-out it copied (IR::UnneededCopies). Run once every line of game code is recorded, so
    # every timer's handler and bend is known.
    def drop_unneeded_field_copies
      return if @field_copies.nil?

      outside = IR::UnneededCopies.names_outside_main_flow(@program)
      forget_dropped_variables(IR::UnneededCopies.drop_each!(@program, @field_copies, outside))
    end

    # The hidden variable +name+ keeps an item of a walk of an Array, on the plain Ruby compiler
    # (RubyCompiler::Walk#as_local), noted as a field copy is. An item's read costs more than a variable's, so it
    # is left out only where the block reads it once at most.
    def note_item_copy(name) = (@item_copies ||= []) << name

    def drop_unneeded_item_copies(&list_kept_to)
      return if @item_copies.nil?

      outside = IR::UnneededCopies.names_outside_main_flow(@program)
      dropped = IR::UnneededCopies.drop_each!(@program, @item_copies, outside, worked_out_once: true, &list_kept_to)
      forget_dropped_variables(dropped)
    end

    # A hidden variable an instance variable keeps of its own, holding the number of the variable
    # +like+ it was handed, noted so that
    # #drop_unwritten_handed_copies can leave it out where no line gives it a number.
    def handed_copy_variable(like:)
      hidden_variable(:handed_copy, like: like).tap { |copy| (@handed_copies ||= []) << copy.name }
    end

    # Each handed copy that only its first line writes is left out, its reads reading the variable
    # it copied (IR::UnneededCopies.drop_unwritten!). Run once every line of game code is recorded.
    def drop_unwritten_handed_copies
      return if @handed_copies.nil?

      needed = copies_of_numbers_play_changes
      forget_dropped_variables(IR::UnneededCopies.drop_unwritten!(@program, @handed_copies - needed))
    end

    # Is +name+ the variable of a number Ruby copies from place to place: one `rand` drew? The
    # plain Ruby compiler adds the ones setup writes (RubyCompiler::SetupWrites).
    def handed_on_number?(name) = name.start_with?("__rand_")

    # The handed copies of a number that a line changes later, which keep theirs: only the plain
    # Ruby compiler hands one on (RubyCompiler::SetupWrites).
    def copies_of_numbers_play_changes = []

    # Only the plain Ruby compiler hands one number to two places (RubyCompiler::SetupWrites).
    def refuse_setup_changes_to_shared_numbers!; end

    # The variables +names+, which a pass left out of the program, forgotten everywhere the builder
    # keeps them: their names, their notes where they are hidden, and their place among the unique
    # names and the fractions, which the program is handed. One pass over the hidden notes
    # serves all of them: a pass drops thousands of names in a big program, and one for each
    # was most of what it cost.
    def forget_dropped_variables(names)
      dropped = names.to_set
      @hidden_variable_notes.reject! { |note| dropped.include?(note.name) }
      names.each do |name|
        forget_variable_name(name)
        @unique_names.delete(name)
        @fraction_vars.delete(name)
        @kept_widths.delete(name)
      end
    end

    # A hidden variable nothing came to need, which then takes no memory and is not reported.
    def forget_hidden_variable(name)
      forget_variable_name(name) if @hidden_variable_notes.reject! { |note| note.name == name }
    end

    # A hidden variable for a loop to count in, declared and named: a `repeat`'s, and the one a step
    # that stands for a loop is handed (IR save_load_list, save_store_list, list_pack).
    def declare_loop_counter
      @repeat_seq += 1
      :"__repeat_#{@repeat_seq}".tap do |index|
        ensure_var(index)
        @unique_names << index
      end
    end

    # A loop of the save machinery, counting in a variable of its own routine's: one for each depth of loops
    # lexically inside one another. Loops that run one after another in a routine share it, and a routine
    # called from inside a loop has variables of its own, so a counter is never reused while it is counting.
    def repeat_in_save_routine(count, **settings, &body)
      depth = @save_loop_depth ||= 0
      index = :"__save_loop_#{@building_routine}_#{depth}"
      ensure_var(index)
      @unique_names << index
      @save_loop_depth += 1
      repeat_counting_in(index, count, **settings, &body)
    ensure
      @save_loop_depth -= 1
    end

    # Is what is recorded now code the game runs as it plays, rather than setting up?
    def recording_game_code? = @container_stack.length > 1

    # The test, loop or routine body game code is being recorded into now: what runs on the same
    # passes as the line being recorded. The compiler notes where a Struct
    # is made with it.
    def recording_container = @container_stack.last # :nodoc:

    # Is +container+ (a #recording_container) open around what is recorded now, so a line recorded
    # now runs only on passes where +container+'s lines run too?
    def recording_inside?(container) = @container_stack.any? { |open| open.equal?(container) } # :nodoc:

    # Is what is recorded now game code under a test the game makes, inside the routine or loop
    # being recorded? Only some passes run it. The compiler asks, since a
    # number a method sets there is one Ruby cannot know after it.
    def recording_under_game_test? = @container_stack.drop(2).any? { |node| %i[if else].include?(node.kind) } # :nodoc:

    # Runs a part's `initialize`. A part game code
    # keeps (`@part ||= Part.new`, #keeping_part), in a scene or the game loop, is made the first
    # time the line runs, as its numbers start once
    # (InstanceVariables.first_number_set_where_reached?), though the line making it plays on
    # every pass: what it puts into its Arrays goes in on the first pass alone (#once_for_part).
    # Made while setting up, it runs once anyway, and nothing changes.
    def making_part # :nodoc:
      return yield unless recording_beyond_piece_repeats?

      (@part_starts ||= []).push(PartStart.new(depth: @container_stack.length, made: Set.new, kept: keeping_parts?,
                                               keeper: @keeper_made_every_pass))
      keeper = @keeper_made_every_pass
      @keeper_made_every_pass = nil # what this part's `initialize` makes is kept, if at all, by this part
      begin
        yield
      ensure
        @keeper_made_every_pass = keeper
        close_part_start(@part_starts.pop)
      end
    end

    # Runs the block, a line of game code keeping a part with `||=` (#keeping_part) in a part of
    # the class named +keeper+, which is itself made again on every pass: in Ruby the part kept is
    # new on every pass too, so it is made every pass (#made_every_pass?), and the refusal of a
    # changing one names +keeper+ (#keeper_made_every_pass).
    def keeping_in_part_made_every_pass(keeper) # :nodoc:
      outer = @keeper_made_every_pass
      @keeper_made_every_pass = keeper
      yield
    ensure
      @keeper_made_every_pass = outer
    end

    # The class name of the part made every pass whose `||=` is making a part now, if one is.
    attr_reader :keeper_made_every_pass # :nodoc:

    # Runs the block, the right side of a line of game code that keeps what it gives with `||=`
    # (`@part ||= Part.new`, `@loads ||= Loads.fill(queue)`), so the parts it makes, and the parts
    # their `initialize` makes, are made one time (#made_every_pass?). Ruby runs the right side
    # once, so its straight-line code is set-up as a kept part's `initialize` is
    # (#recording_kept_part_start?), and a change it makes to a plain Ruby Array or a plain
    # number of any object happens once. Each such change is noted on +changes+, since a right
    # side that gives nil or false runs again on the next pass and its changes are then made
    # every pass (the compiler refuses them).
    def keeping_part(changes = []) # :nodoc:
      @keeping_parts = (@keeping_parts || 0) + 1
      (@kept_right_sides ||= []).push(KeptRightSide.new(depth: @container_stack.length,
                                                        part_starts: (@part_starts || []).length, changes: changes))
      yield
    ensure
      @kept_right_sides.pop
      @keeping_parts -= 1
    end

    # A right side of `||=` being run (#keeping_part): where its code records, how many parts were
    # being made around it, and the changes to plain Ruby values it made.
    KeptRightSide = Data.define(:depth, :part_starts, :changes)

    # The changes to plain Ruby values the right side of `||=` being run now has made, which a
    # change let through as set-up (#recording_kept_part_start?) is added to, in the `initialize`
    # of a part it makes too: a right side that gives nil or false makes that part again on the
    # next pass. Nil where no right side is being run.
    def kept_right_side_changes = @kept_right_sides&.last&.changes # :nodoc:

    # The right side of `||=` being run now, where no part started inside it is being made.
    def innermost_kept_right_side
      side = @kept_right_sides&.last
      side if side && (@part_starts || []).length == side.part_starts
    end
    private :innermost_kept_right_side

    def keeping_parts? = (@keeping_parts || 0).positive?
    private :keeping_parts?

    # Is a part made now made again on every pass in Ruby: made by game code, and not kept
    # (#keeping_part)? The compiler refuses one whose numbers change.
    def made_every_pass? = recording_beyond_piece_repeats? && !keeping_parts? # :nodoc:

    # Runs the block, which records the round of a repeat VBlank writes itself around a block of
    # the game (a data pack part in pieces runs its block once for each piece, in one). That repeat
    # is how the unpacking program plays the pieces, not code the game runs every frame, so a part
    # the game makes inside it is made once, as one made at set-up is. A repeat the game writes
    # inside the block still counts.
    def recording_repeat_of_pieces # :nodoc:
      @repeats_of_pieces = (@repeats_of_pieces || 0) + 1
      yield
    ensure
      @repeats_of_pieces -= 1
    end

    # Is what is recorded now code the game runs as it plays (#recording_game_code?), not counting
    # the repeats of #recording_repeat_of_pieces? A part is made once where this is false.
    def recording_beyond_piece_repeats? = @container_stack.length - (@repeats_of_pieces || 0) > 1
    private :recording_beyond_piece_repeats?

    # Runs the block with what it records (a list made and filled) set to run once at program
    # start (#at_boot), wherever the build is recording, and returns what the block returns. A
    # part's Array made the game's in game code is
    # made this way, since the game must make it once, not on every pass of the line.
    def recording_at_boot # :nodoc:
      holder = IR::Build.loop_
      @container_stack.push(holder)
      made = begin
        yield
      ensure
        @container_stack.pop
      end
      holder.children.dup.each { |node| at_boot(node) }
      made
    end

    # The part's things are in: its hidden number holds 1 from here on. Set inside the test the
    # last push recorded, where that ends the `initialize`, so a pass after the first sets nothing.
    def close_part_start(start)
      return unless start.started

      branch = start.branch
      return start.started.write_value(1) unless branch && @container_stack.last.children.last.equal?(branch)

      open_container(branch, branch.cond)
      begin
        start.started.write_value(1)
      ensure
        close_branch
      end
    end
    private :close_part_start

    # A part being made in game code (#making_part): where its `initialize` records, the Arrays it
    # made there, its hidden number, whether a #once_for_part is open, and the last test one made.
    PartStart = Struct.new(:depth, :made, :started, :once_open, :branch, :kept, :keeper, keyword_init: true)

    # The Array +name+ (a list, or the pool an Array of Structs is) is made while a part is being
    # made, so what that part's `initialize` puts into it goes in once (#once_for_part). Every part
    # being made takes note: one made inside another's `initialize` is made once with it, and an
    # object Ruby makes while the Array is declared opens a #making_part of its own.
    #
    # A part game code makes without keeping it (#keeping_part) is a new one on every pass in Ruby,
    # with its Arrays made and filled again, so making one there is refused.
    def note_made_in_part(name) # :nodoc:
      (@part_starts || []).each do |start|
        next unless part_start_code?(start)

        refuse_array_in_repeated_part!(name, start.keeper) unless start.kept
        start.made << name
      end
    end

    def refuse_array_in_repeated_part!(name, keeper)
      if keeper
        raise DSL::Refused,
              "This line makes a new object and keeps it in a `#{keeper}`, and its `initialize` makes the Array " \
              "`#{name}`. But the `#{keeper}` is made in code that runs every frame, so in Ruby a new `#{keeper}` " \
              "is made on every pass, and it makes and fills a new Array. To fix this, make the `#{keeper}` " \
              "above the game loop, or keep it in an instance variable too, like `@part ||= #{keeper}.new(...)`." \
              "#{Messages::AuthorSource.at_author_line}"
      end
      raise DSL::Refused,
            "This line makes a new object in code that runs every frame, and its `initialize` makes the Array " \
            "`#{name}`. In Ruby each new object makes and fills its Array again. To fix this, make the object " \
            "above the game loop, or keep it in an instance variable, like `@part ||= Part.new(...)`, so it is " \
            "made one time.#{Messages::AuthorSource.at_author_line}"
    end
    private :refuse_array_in_repeated_part!

    # Records what the block records (a push into the Array +name+, or its making) so it runs only
    # on the first pass of the part being made, where #making_part is open, the part made +name+
    # in its `initialize` (#note_made_in_part), and the block is in that `initialize`'s
    # straight-line code or a test there. A push into an Array handed in, and anything in a
    # routine, loop or timer the `initialize` opens, plays every time, as written.
    def once_for_part(name) # :nodoc:
      start = @part_starts&.last
      return yield unless start && start.made.include?(name) && !start.once_open && part_start_code?(start)

      start.started ||= hidden_variable(:part_started)
      (@part_started_by_array ||= {})[name] = start.started.name
      start.once_open = true
      # Pushes one after another (a Ruby loop filling the Array) share one test.
      if (branch = start.branch) && @container_stack.last.children.last.equal?(branch)
        open_container(branch, branch.cond)
      else
        start.branch = open_branch(Build.binop(:==, DSL::Value.node_for(start.started), Build.int(0)))
      end
      begin
        yield
      ensure
        close_branch
        start.once_open = false
      end
    end

    # The hidden number that keeps the Array +name+ (a list, or a pool's name) to one filling by its
    # part's `initialize` (#once_for_part), or nil. A save that keeps the Array keeps it too.
    def part_started_for(name) = @part_started_by_array&.fetch(name, nil) # :nodoc:

    # Is the builder recording the straight-line code of the `initialize` of a part game code keeps
    # (`@part ||= Part.new`, #keeping_part), or of a part that `initialize` makes? Ruby runs that
    # code once, so a change it makes to another object's plain Ruby Array or plain number happens
    # once, while the game is built, as in Ruby. Not under a test there: Ruby would run both sides
    # of it while building, where the game runs one. The compiler asks.
    #
    # So is the straight-line code of a right side of `||=` being run (#keeping_part), however
    # many calls down: Ruby runs it once too.
    def recording_kept_part_start? # :nodoc:
      side = innermost_kept_right_side
      return @container_stack.length == side.depth if side

      start = @part_starts&.last
      !start.nil? && start.kept && @container_stack.length == start.depth
    end

    # Is the builder recording in +start+'s `initialize` itself, under nothing but tests?
    def part_start_code?(start)
      @container_stack.length >= start.depth &&
        @container_stack.drop(start.depth).all? { |node| %i[if else].include?(node.kind) }
    end
    private :part_start_code?

    # Is the body being built now a routine's that is not a scene's? It runs wherever it is
    # called, inside a walk of a pool among them. DSL::StructArray#shift asks.
    def building_callable_routine? = !@building_routine.nil? && @building_scene.nil? # :nodoc:

    # The outermost body of game code being recorded now: the routine, scene or loop it is in,
    # nil while setting up. The compiler tells two routines apart by it.
    def recorded_routine_body = @container_stack[1]

    # The game variables made for part instance variables, which a `var` line may not name again.
    attr_reader :part_variables

    # What the game block's own
    # `game_variables` lines name and mark: the names they give and the marks `saved: false` sets
    # (DSL::GameVariables::BlockMarks).
    attr_reader :game_variable_marks

    private

    # #open_repeat's loop for a test that records statements. The statements were recorded where
    # the test was worked out, and move into the loop here. Two containers are opened, the loop
    # and the `else` the body goes in, and #close_repeat closes both.
    #
    # The test is not given #inline_held_expressions: a held place's store is one of the
    # statements, so it is set afresh each round before the test reads it. Nor does the `else`
    # gate what is declared in the body (no #open_container), as the plain repeat's body is not.
    def open_repeat_rerunning_test_statements(most_passes, index, stop_node, test_statements)
      stopped = declare_stop_flag(index)
      push_open_repeat(Build.repeat(DSL::Value.node_for(most_passes), index, stop_when: Build.var_ref(stopped)))
      @container_stack.push(emit_test_asking(stopped, stop_node, test_statements))
      @open_repeat_container_counts[-1] += 1
    end

    # #repeat's loop for a `stop_when:` whose working out recorded +test_statements+
    # (#take_trailing_test_statements): the loop #open_repeat_rerunning_test_statements makes,
    # given a block for its body, which is handed +index_value+.
    def repeat_rerunning_test_statements(count, index, index_value, stop_node, test_statements, &block)
      stopped = declare_stop_flag(index)
      push_container(Build.repeat(DSL::Value.node_for(count), index, stop_when: Build.var_ref(stopped))) do
        @container_stack.push(emit_test_asking(stopped, stop_node, test_statements))
        begin
          run_block(index_value, &block)
        ensure
          @container_stack.pop
        end
      end
    end

    # The loop's stop flag, a variable of its own, set to 0 here before the loop.
    def declare_stop_flag(index)
      stopped = :"#{index}_stopped"
      ensure_var(stopped)
      @unique_names << stopped
      record(Build.set(stopped, 0))
      stopped
    end

    # Inside the loop: +test_statements+, then an `if` on +stop_node+ that sets +stopped+, whose
    # `else` is given back for the body.
    def emit_test_asking(stopped, stop_node, test_statements)
      test_statements.each { |statement| attach(statement) }
      ask = Build.if_(stop_node, Build.set(stopped, 1))
      ask.else = Build.else_
      record(ask)
      ask.else
    end

    # The statements +node+ (a loop's test, worked out before the loop) needs run before each time
    # it is read (#register_statements_for_value), and those the statements themselves need, taken
    # out of the open container. They are taken only when they are the last statements recorded
    # there, so nothing written between them and the loop reads what they set; otherwise none are,
    # and the test reads them once, before the loop.
    def take_trailing_test_statements(node)
      return [] if @value_statements.empty?

      children = @container_stack.last.children
      needed = {}.compare_by_identity
      waiting = [node]
      until waiting.empty?
        waiting.pop.walk.each do |part|
          @value_statements.fetch(part, []).each do |statement|
            next if needed.key?(statement)

            needed[statement] = true
            waiting << statement
          end
        end
      end
      here = children.select { |statement| needed.key?(statement) }
      return [] if here.empty? || !children.last(here.size).each_with_index.all? { |statement, at| statement.equal?(here[at]) }

      children.pop(here.size)
    end

    # Records +node+, a game `while`'s repeat, and opens it until #close_repeat.
    def push_open_repeat(node)
      record(node)
      @container_stack.push(node)
      @open_repeat_container_counts.push(1)
      @game_whiles += 1
    end

    # +node+ (a loop's test), with every read of a variable #register_held_expression named
    # replaced by the expression it holds, and those inside it in turn; +node+ itself where it
    # reads none. A copy, so the expression stays as it is where it was written.
    def inline_held_expressions(node)
      return node if @held_expressions.empty? || !reads_held_expression?(node)
      return inline_held_expressions(@held_expressions.fetch(node.name).copy) if held_expression_read?(node)

      fresh = node.copy
      replace_held_expression_reads!(fresh)
      fresh
    end

    def held_expression_read?(node) = node.is_a?(IR::Nodes::VarRef) && @held_expressions.key?(node.name)

    def reads_held_expression?(node)
      node.is_a?(IR::Node) && (held_expression_read?(node) || node.operand_nodes.any? { |part| reads_held_expression?(part) })
    end

    # Each read of a held variable among +node+'s operands, however deep, replaced by what it holds.
    # A read held in a list of nodes cannot be replaced, and raises rather than read a stale place.
    def replace_held_expression_reads!(node)
      node.operand_nodes.each do |part|
        if held_expression_read?(part)
          replaced = node.replace_operand(part, inline_held_expressions(@held_expressions.fetch(part.name).copy))
          raise IR::InvariantError, "#{node.kind} holds a read of #{part.name} in a list, which a loop's test cannot inline" unless replaced
        else
          replace_held_expression_reads!(part)
        end
      end
    end

    def open_container(node, shown_while)
      refuse_game_test_in_scene_setup!(node)
      @container_stack.push(node)
      @shown_while.push(shown_while)
    end

    # --- Boot-time initialization ---

    # Register a statement to run once at program start, before anything else. It's
    # for hidden state that must begin from a known value because console RAM isn't
    # zero at power-on — the random seed, a timer's frame counter. #emit_boot_inits
    # hoists these to the very front at finalize, so they can be recorded from deep
    # inside a loop or scene yet still run once, up front.
    def at_boot(node)
      # A list marked `fast: true` can be refused at build time, at the line that declares it.
      node.source ||= caller_source_location if node.kind == :list_new && node.fast
      @boot_inits << node
    end

    # Hoist every registered boot statement to the front of the program, keeping
    # the order they were registered in, so all hidden state is set before the
    # game starts.
    def emit_boot_inits
      @boot_inits.reverse_each { |node| prepend_to_program(node) }
    end

    # Put +node+ first in the program, owned by it.
    def prepend_to_program(node)
      @program.children.unshift(node)
      node.parent = @program
    end

    # A fixed marker written alongside the saved variables so a fresh cartridge
    # (whose save memory holds random power-on garbage) is told apart from one that
    # already holds real saved data. Any stable, unlikely value does; this spells
    # "SAV1" in bytes.
    SAVE_MAGIC = 0x53415631

    # If the program declared any `save_var`s, add the one boot step that loads them
    # (or writes their defaults on a fresh cartridge). Registered at boot like the
    # other hidden-state setup, so it runs once before the game starts. On flash they are kept
    # in a record of their own, which loads them itself (see SaveVarRecord).
    def register_save_init
      return if @persisted.empty? || @saves&.save_vars_in_record?

      at_boot(Build.save_init(vars: @persisted, magic: SAVE_MAGIC))
    end

    # Record a mirror-to-save-memory right after a persisted variable changed, so
    # what's saved always matches what the game just did. A no-op for an ordinary
    # variable, so every mutation verb can call it without checking first.
    def mirror_save(name)
      entry = @persisted.find { |v| v.name == name }
      record(Build.save_store(name, entry.slot)) if entry
    end

    # Whether +name+ is a persisted variable (declared with `save_var`).
    def persisted?(name)
      @persisted.any? { |v| v.name == name }
    end

    # Which scenes are shown for which state, read from the scene dispatch (case nodes):
    # a scene func named as a case target is presented only while the dispatched
    # variable holds a value of a clause naming it. Maps a scene func name → [state_var,
    # values], so a sprite/HUD declared inside that scene can be gated to when the scene is
    # live. A scene picked by several values (`when 1, 2 then call :over`) is up for each.
    #
    # Where two variables have an arm for a scene, it follows the first that can pick it
    # (#pick_reaches?).
    def scan_scene_gates
      forget_pick_flow
      arms = Hash.new { |hash, target| hash[target] = [] }
      @program.walk do |node|
        next unless node.kind == :case

        node.clauses.each { |value, target| arms[target] << [node, value] }
      end
      arms.to_h do |target, found|
        mixed = found.any? { |node, _| node.var != found.first.first.var }
        var = ((mixed && found.find { |node, _| pick_reaches?(node, target) }) || found.first).first.var
        [target, [var, found.filter_map { |node, value| value if node.var == var }.uniq.freeze].freeze]
      end
    end

    # Marks on each dispatch of scenes the scenes its variable never holds the name of, where more
    # than one variable picks scenes: a `call` of a name has an arm for every scene, and two
    # scenes can be up together only where two lines can pick them.
    def mark_unreached_scene_picks
      picks = scene_picks
      return if picks.map(&:var).uniq.size < 2

      forget_pick_flow
      picks.each do |node|
        never = node.clauses.map(&:last).uniq.reject { |target| pick_reaches?(node, target) }
        node.unreached_scenes = never.freeze unless never.empty?
      end
    end
    private :mark_unreached_scene_picks

    # Can the dispatch +node+ pick +_target+, which it has an arm for? The plain Ruby compiler
    # makes a dispatch over every scene, whose variable may never hold some of their names.
    def pick_reaches?(_node, _target) = true
    private :pick_reaches?

    # Does the build know that +node+ can pick +target+? The plain Ruby compiler cannot tell where
    # the name is read from an Array the game changes.
    def pick_known_to_reach?(node, target) = pick_reaches?(node, target)

    # What a build worked out to answer #pick_reaches?, kept only while the program is unchanged.
    def forget_pick_flow; end
    private :pick_known_to_reach?, :forget_pick_flow

    # Gate an object's visibility to its scene: a scene-owned object is shown only when
    # both its own shown-flag is set AND its scene is the active one. Rides the object's
    # existing per-frame `active` value, so presentation stays automatic — nothing new to
    # call, and no per-draw flag in game code. Outside a scene, visibility is unchanged.
    # Which game state a declaration belongs to, or nil where it belongs to none and is
    # always there. The gate above gives the same thing as a run-time test; this gives it
    # as a name, which is what something deciding what has to be in memory at once needs.
    def declaring_scene = @building_scene

    # The routine of the scene whose lines are being read, picked by a dispatch or not.
    def scene_routine_building = @building_scene || (@scene_laid_out && @building_routine)

    # A scene's body that no dispatch picks, whose lines never run.
    def body_of_unpicked_scene? = !@scene_laid_out.nil? && @current_scene_gate.nil?

    def gated_by_scene(active_node)
      return Build.int(0) if body_of_unpicked_scene? && hides_unpicked_scenes?
      return active_node unless @current_scene_gate

      Build.binop(:*, active_node, scene_up(@current_scene_gate))
    end

    # "The scene +gate+ names is the one up": the variable the game picks its scenes with holds
    # a value that picks it. A gate is that variable and those values.
    def scene_up((state_var, values))
      values.map { |value| Build.binop(:==, Build.var_ref(state_var), Build.int(value)) }
            .reduce { |either, other| Build.binop(:or, either, other) }
    end

    # +node+, run only while the scene +gate+ names is up — or as it is, for a nil gate: a
    # thing declared outside every scene is there in all of them.
    def while_scene_up(gate, node) = gate ? Build.if_(scene_up(gate), node) : node

    # +node+, run while any scene of +gates+ is up: a background of one name declared in
    # several scenes is written for while any of them is. A nil among them is a declaration
    # outside every scene, which is there in all of them. +gates+ is never empty: a background
    # declared only in scenes never picked gets no write at all (#backgrounds_that).
    def while_any_scene_up(gates, node)
      return node if gates.include?(nil)

      Build.if_(gates.map { |gate| scene_up(gate) }.reduce { |either, other| Build.binop(:or, either, other) }, node)
    end

    # Gate a declaration's visibility on the conditions it was written under, so a
    # blinking prompt is the plain thing an author would write:
    #
    #   draw_text "PRESS START", 76, 100, :gray if blink == 1
    #
    # Text on a tiled screen is not painted where the call sits — it becomes little glyph
    # sprites the console composites every frame, from a list settled once at build time.
    # So the `if` around the call would otherwise decide nothing at all: the glyphs are
    # declared inside it, and then shown on every frame regardless, which reads as a
    # prompt that never blinks. Carrying the condition onto the glyph itself is what makes
    # the two agree — it is shown exactly while the test holds, which is what the line asks for.
    #
    # A condition is 0 or 1, so several nested ones multiply together, the same way
    # #gated_by_scene folds in "and this scene is the live one". Each is copied because a node
    # belongs to one place in the tree, and these already belong to their `if`.
    def gated_by_open_conditions(active_node)
      @shown_while.reduce(active_node) { |node, cond| Build.binop(:*, node, cond.copy) }
    end

    # Fill every frame's present-objects node with the complete object list once all
    # scenes are built — a scene declares its sprites/HUD inside its own body (built after
    # the game loop), so the list isn't known when wait_vblank records the node. A frame
    # that ends up with no objects drops the node, so an object-free program is unchanged.
    #
    # Sprites and a pool's slots are listed together, in the order the game declared them,
    # so a pool takes its place among the sprites by the same rule two sprites follow: the
    # one declared later is in front. The HUD comes last, over all of them.
    def finalize_present_lists
      names = move_front_sprites_last(arrange_draw_orders(in_stack_order(@sprite_objects + @hud_objects)))
      @present_nodes.each do |node|
        if names.empty?
          node.parent&.children&.delete(node)
        else
          node.names = names
          node.orders = draw_order_runs(names)
        end
      end
    end

    # +names+ with every sprite marked in front (IR::Nodes::Object#in_front) moved after the rest,
    # each keeping its order: a console that keeps a priority bit in each sprite shows the front
    # sprite's pixel and only then asks its priority, so a sprite in front must be in front of
    # every sprite not in front, or one of those over it would put it behind a cell in front.
    def move_front_sprites_last(names)
      front = @program.walk.select { |node| node.kind == :object && node.in_front }.map(&:name)
      return names if front.empty?

      ahead, behind = names.partition { |name| front.include?(name) }
      behind + ahead
    end

    # The objects to draw, arranged the way the declared layers ask for. This is the
    # one place a frame's drawing order is settled: the list every backend is handed
    # already sets what goes in front of what, so no backend works it out for itself
    # and two of them cannot come to different answers.
    #
    # The layer is read back off the objects in the tree rather than kept beside them
    # here, because the tree is where a backend will read it too — one fact, one place.
    def in_stack_order(names)
      # The boot statements are not in the tree yet (#emit_boot_inits hoists them after this): an object
      # a pool declares at boot is read from them, or it would name no layer and stay where it was put.
      in_tree = [@program, *@boot_inits].flat_map { |node| node.walk.to_a }
      layer_of = in_tree.each_with_object({}) do |node, found|
        found[node.name] = node.layer if node.kind == :object
      end
      IR::Stacking.order_by_stack(names, @layer_stack) { |name| layer_of[name] }
    end

    # Move every background's scroll write to the frame boundary.
    #
    # The display re-reads a background's scroll position for every line it draws, so
    # writing it while the picture is being drawn shifts only the lines below that
    # point and the screen tears in half. Writing it in the gap between frames
    # instead means a game can work out where its camera goes anywhere in the frame,
    # take as long as it likes, and never tear.
    #
    # The writes are placed here rather than where scroll was called because which
    # backgrounds scroll is only known now: a scene's body is built after the loop
    # that dispatches to it. Each boundary gets fresh nodes, so no node is shared
    # between two places in the tree.
    #
    # A program with no frame boundary (no game loop) keeps the writes where they
    # were called — nothing is pacing it, so there is no gap to move them to.
    #
    # Each write is gated to its owning scene, the same as a scene-owned sprite, HUD glyph
    # or turning background (see #finalize_background_affine). Where a background sits is a
    # property of the layer rather than of the background, and scenes take turns with the
    # layers — so two backgrounds that share one both write its position every frame, and
    # the one declared later wins wherever they disagree. A title screen of drifting
    # scenery handing over to a game that starts at the top of its map was pinned still by
    # the game's nought, on a screen the game was not even on.
    #
    # A background that turns has its scroll written with its turn (#finalize_background_affine).
    def finalize_background_scrolls
      inline = @inline_scroll_nodes.reject { |node| declared_background(node.name).scrolls_as_it_turns? }
      flat = backgrounds_that { |background| background.scrolls? && !background.turns_each_frame? }
      write_between_frames(inline, flat) { |name, background| scroll_write_node(name, background) }
    end

    # Show where each status bar's top is, in the gap between frames, gated to its scene, for
    # the reason a scroll is written there: the display reads where the bar starts as it draws
    # each line, so a bar moved while it draws would split the picture. Every bar has one, moved
    # or not, since its top is a variable (see Tiled#status_bar).
    def finalize_status_bars
      # A bar the game moves goes up at the row it moved it to (IR::SceneHandover#writes_on_put_up).
      moved = @inline_bar_nodes.map(&:name)
      @program.walk.each { |node| node.bar_moved = true if node.kind == :background && moved.include?(node.name) }
      write_between_frames(@inline_bar_nodes, backgrounds_that { |background| background.node.bar? }) do |name, background|
        covers = @bars_covering[name]
        while_any_scene_up(background.scene_gates,
                           Build.place_bar(name, top: Build.var_ref(IR::Nodes::Background.bar_top_var(name)),
                                                 covers: covers && Build.var_ref(covers)))
      end
    end

    # On a console whose picture shows the pass before, a background put up in a pass shows the
    # place it had at the last wait, not one the game has moved it to since
    # (IR::SceneHandover#writes_on_put_up). So that place is copied after every wait, for each
    # background the game moves that can go up once the game loop runs. A number beside the copies
    # says that no wait has ended yet, and until one has, a put-up takes the place as it is.
    #
    # Must not ask whether the game moves it ahead of its put-up: that takes every way a program
    # can run, and a way missed is a wrong picture with no error.
    def finalize_places_at_wait
      return if @console.sprites_placed_before_wait || @frame_boundaries.empty?

      handover = IR::SceneHandover.of(@program)
      again = handover.names_put_up_after_setup
      kept = @program.walk.select do |node|
        node.kind == :background && again.include?(node.name) && !handover.place_writes(node).empty?
      end
      return if kept.empty?

      kept.each { |node| node.keeps_place_at_wait = true }
      copies = kept.uniq(&:name).flat_map { |node| handover.place_writes(node) }
                   .each_with_object({}) { |write, all| all.merge!(places_at_wait_copied(write)) }
      not_waited = IR::Nodes::Background::NOT_WAITED_VAR
      at_boot(Build.set(not_waited, Build.int(1)))
      copies[not_waited] = Build.int(0)
      copies.each_key { |var| ensure_var(var) }
      write_between_frames([], copies) { |var, number| Build.set(var, number.copy) }
    rescue IR::Modes::Conflict
      # A routine drawn from screens of different modes, which the lowering refuses as a
      # BuildError in its own words. Nothing is built from such a program.
    end

    # The variables that hold +write+'s place at a wait, each with the number it copies.
    def places_at_wait_copied(write)
      return { IR::Nodes::Background.bar_top_at_wait_var(write.name) => write.top } if write.kind == :place_bar

      x, y = IR::Nodes::Background.scroll_at_wait_vars(write.name)
      { x => write.x, y => write.y }
    end

    # Show the box each background is held to, in the gap between frames, gated to its scene, for
    # the reason a scroll is written there: the display reads which layers show where as it draws
    # each line, so a box moved while it draws would show two boxes on one picture. Every
    # declaration of the name carries the variable that holds whether it is held, which goes back to
    # everywhere as its scene takes over (IR::SceneHandover). A background the game hides
    # (`hide`) and never holds to a box of some size has every write marked whole
    # (Nodes::BoxBackground), the ones left where the game set them in a program with no frame
    # boundary too. One only ever shown everywhere is not marked, and builds as it did.
    def finalize_background_boxes
      boxed = backgrounds_that(&:held_to_box?)
      held = boxed.to_h { |name, background| [name, background.box.last] }
      @program.walk.each { |node| node.boxed = held[node.name] if node.kind == :background && held.key?(node.name) }
      whole = boxed.select { |_, background| background.hidden_whole && !background.boxed_in_part }.keys
      @inline_box_nodes.each { |node| node.whole = true if whole.include?(node.name) }
      write_between_frames(@inline_box_nodes, boxed) do |name, background|
        x, y, width, height, on = background.box.map { |var| Build.var_ref(var) }
        while_any_scene_up(background.scene_gates,
                           Build.box_background(name, x: x, y: y, width: width, height: height, held: on,
                                                      whole: whole.include?(name) || nil))
      end
    end

    # Everything the build knows about the background called +name+ — the record
    # {Tiled#background} made on the line that declared it.
    #
    # fetch, not a lookup that makes one: every caller but that verb is reached from a
    # handle the verb already handed back, so a name with no record is a bug here rather
    # than something to shrug at. Made silently, an empty record would be written into,
    # walked at finalize, and emit a write for a background that does not exist.
    def declared_background(name)
      @backgrounds.fetch(name)
    end

    # The declared backgrounds the block returns true for, in declaration order —
    # `backgrounds_that(&:scrolls?)`.
    def backgrounds_that
      @backgrounds.select { |_name, background| !declared_on_no_screen?(background) && yield(background) }
    end

    # Declared only in scenes never picked, so no line of the game puts it up. It gets nothing
    # written each frame: a write names it, and a background the game names is one every backend
    # keeps room for (IR::Stacking.scenery_reached).
    def declared_on_no_screen?(background) = background.scene_gates&.empty?

    # Put a write per thing in the gap between frames, at every frame boundary there is — the
    # shared half of the passes above and below, which differ only in what they are about
    # (the backgrounds that scroll, the ones handed a map, the lists of colours that change)
    # and what each one writes. +things+ is those, by name; the block is handed each
    # name and what is kept about it, and gives back the write.
    #
    # +inline_nodes+ are the writes recorded where the author called for them, dropped here
    # because there is a better place to put them. A program with no frame boundary keeps
    # them: nothing is pacing it, so there is no gap to move them to.
    #
    # They are written back to front, because each write is inserted directly after the wait
    # and so pushes the one before it further along — reversing puts them back in the order
    # they were declared.
    def write_between_frames(inline_nodes, things)
      return if things.empty? || @frame_boundaries.empty?

      # The line of the first write each name replaces, for a message about the write that stands
      # for it.
      lines = inline_nodes.reverse.to_h { |node| [node.name, node.source] }
      inline_nodes.each { |node| node.parent&.children&.delete(node) }

      @frame_boundaries.each do |wait_node|
        container = wait_node.parent
        at = container&.children&.index(wait_node)
        next if at.nil?

        things.reverse_each do |name, thing|
          node = yield(name, thing)
          node.default_source!(lines[name]) if lines[name]
          container.children.insert(at + 1, node)
          node.parent = container
        end
      end
    end

    # A write made only on a frame where the answer changed. +requested+ is the variable
    # holding what the game last set, and +in_force+ the one holding what the write last put
    # in place; they differ exactly on the frame to write on, and the write then makes them
    # agree. See #finalize_background_maps for why it is two variables and not a write
    # where the game set it.
    def write_if_changed(requested:, in_force:, write:)
      # A fresh var_ref each time: no node is ever shared between two places in the tree.
      Build.if_(Build.binop(:!=, Build.var_ref(requested), Build.var_ref(in_force)),
                *Array(write),
                Build.set(in_force, Build.var_ref(requested)))
    end

    # Copy a whole map into a background's cells, in the gap between frames, and only on a
    # frame where the answer changed.
    #
    # A cell of a map is one half-word, so `set_tile` can write it wherever the game
    # happens to be: nothing can read a half-word half-written, and the worst that happens
    # is one 8-pixel cell split across a single frame. A whole map is thousands of cells,
    # and there the same write really would show half of the old room and half of the new.
    # So the copy waits for the gap, which is the one moment the display is not reading.
    #
    # Why two variables rather than a copy where `show_map` was called. `show_map` sets
    # which map is showing — a statement about the world, the same shape as a scroll
    # position — so a game may call it every frame, from inside a branch, from a scene. What
    # the console must not do is copy thousands of cells every frame. Holding what the game
    # SET apart from what is really in the cells turns that into one comparison: they
    # differ exactly on the frame the answer changed, which is the frame to copy on.
    def finalize_background_maps
      asked = @inline_map_nodes.group_by(&:name).transform_values do |nodes|
        nodes.map { |node| IR::DownSceneChanges.routine_holding(node) }.uniq
      end
      write_between_frames(@inline_map_nodes, backgrounds_that(&:swaps_maps?)) do |name, background|
        # ...and the walls the game changes of it are the new map's, as declared, from then on.
        walls = every_kept_walls.select { |kept| kept.background == name }.map { |kept| Build.set(kept.fresh, Build.int(0)) }
        write_if_changed(requested: background.shown_map, in_force: background.live_map,
                         write: [Build.show_map(name, which: Build.var_ref(background.shown_map),
                                                      asked_from: asked.fetch(name, [])), *walls])
      end
    end

    # A background declared by a scene class can be named before its scene first runs, so a change
    # to it from outside can come before there is anything of it on the screen. Such a background
    # is marked, so a lowering tests for that (IR::DownSceneChanges). One declared in a
    # `scene ... do` block is not: its name is nil until the block runs.
    def mark_scene_class_backgrounds
      @program.walk.each do |node|
        node.of_scene_class = true if node.kind == :background && scene_setups.key?(node.scene)
      end
    end

    # Show the cells a held background's pass changed, all at once, at each frame boundary.
    #
    # One write for the whole program, however many backgrounds are held: the changes wait in
    # one queue, in the order they were made (see IR::Nodes::ShowHeldTiles). It goes in the gap
    # before a map handed over in the same pass, as an unheld change written during the pass
    # lands before that map's copy: a change made in the pass that walks into another room is
    # gone with the room either way. A program with no frame boundary has no moment to hold the
    # changes for, so its changes are written where the game makes them.
    def finalize_held_tiles
      changes = @held_tile_changes || []
      return if changes.empty?
      return changes.each { |node| node.held = nil } if @frame_boundaries.empty?

      write_between_frames([], { held: true }) { Build.show_held_tiles }
    end

    # Write a layer's colours into the display's table, in the gap between frames, and only
    # on a frame where the answer changed — the colour twin of the map copy above, and held
    # apart the same way and for the same reasons.
    #
    # The gap matters more here than the saving does. Every pixel on screen is drawn by
    # looking its colour up in one shared table, so a table written while the display is
    # reading shows the top of the screen in one set of colours and the bottom in another.
    def finalize_background_colors
      return share_colors_at_write_sites if @frame_boundaries.empty?

      write_between_frames(@inline_color_nodes, color_writes) do |_name, color|
        write = write_if_changed(requested: color.requested, in_force: color.in_force,
                                 write: color_write_statements(color))
        # Gated to the owning scene, as a scroll is: a scene's backgrounds draw from colour
        # groups other scenes use while they are up, so a list asked for from elsewhere waits
        # until its scene is back, and goes in then.
        while_any_scene_up(color.gates, write)
      end
    end

    # Move every affine background's matrix write to the frame boundary — the same
    # reason {#finalize_background_scrolls} moves scroll writes there: the console reads
    # a background's rotate/scale registers for the whole frame it draws, so writing them
    # mid-frame would show two different pictures on one screen. See that method for the
    # rest of the reasoning; this is its `rotate`/`scale` sibling.
    #
    # Each write is gated to its owning scene (see #defer_affine_write), the same as a
    # scene-owned sprite or HUD glyph — a background turned only inside one scene must stop
    # writing BG2's registers once that scene isn't the live one — and gated again on the
    # turn having actually moved, which is #affine_write_if_changed below.
    def finalize_background_affine
      # A pivot can be named after the turn that reads it (`.scale(2.0).turns_around(...)`),
      # and a program with no frame boundary keeps the writes where the author put them —
      # so the ones being kept are told now, when every line has been read.
      @inline_affine_nodes.each do |node|
        pivot = declared_background(node.name).pivot
        next if pivot.nil?

        node.around_x, node.around_y = pivot
        node.map_x, node.map_y = declared_background(node.name).pivot_map_point || pivot
      end

      scrolled = backgrounds_that(&:scrolls_as_it_turns?)
      scrolled.each_value { |background| start_scroll_at_map_point(background) }
      scrolls = @inline_scroll_nodes.select { |node| declared_background(node.name).scrolls_as_it_turns? }
      write_turns_with_scrolls_in_place(scrolled, scrolls) if @frame_boundaries.empty?
      write_between_frames(@inline_affine_nodes + scrolls, backgrounds_that(&:turns_each_frame?)) do |name, background|
        affine_write_if_changed(name, background)
      end
    end

    # A scroll says where the map lies, and so does the point of the map the game put at the pivot
    # (`map_point:`): a turn with no scroll moves the map by the distance between the two points,
    # and a scroll takes that distance's place. So a background with both starts scrolled by it,
    # and lies where the point puts it until the game moves it.
    def start_scroll_at_map_point(background)
      return if background.pivot_map_point.nil?

      starts = [background.scroll_x, background.scroll_y].zip(background.pivot_map_point, background.pivot)
                                                         .to_h { |var, at_pivot, pivot| [var, at_pivot - pivot] }
      @boot_inits.each { |node| node.value = Build.int(starts[node.var]) if node.kind == :set && starts.key?(node.var) }
    end

    # With no gap between frames, the turn and the scroll of a background that has both are written
    # where the game wrote either: each such line writes the pair, as the gap does.
    def write_turns_with_scrolls_in_place(scrolled, scrolls)
      (@inline_affine_nodes + scrolls).each do |node|
        background = scrolled[node.name]
        replace_statement_with(node, *turn_writes(node.name, background)) if background && node.parent
      end
    end

    # The statements that show background +name+ turned as the game has it now and, for one that
    # scrolls too, where its scroll has it. The scroll comes straight after the turn, which on its
    # own puts the map back where the pivot has it.
    def turn_writes(name, background)
      turn = Build.affine_background(name, angle: Build.var_ref(background.angle), scale: Build.var_ref(background.scale),
                                           around: background.pivot || @console.middle, map_point: background.pivot_map_point)
      return [turn] unless background.scrolls?

      [turn, Build.scroll_background(name, x: Build.var_ref(background.scroll_x), y: Build.var_ref(background.scroll_y))]
    end

    # Write the turn only on a frame where it changed — the same two-variables trick
    # {#finalize_background_maps} plays on a map, and here it buys something the map's
    # version does not.
    #
    # A picture that has stopped moving is told to hold still by being told nothing, and
    # the display holds it: the numbers that set how the layer is turned and where it is
    # pinned stay where they were put. So writing them again every frame is not only work
    # nobody asked for — a divide and two table lookups before the write itself — it is
    # a risk the still picture has no reason to run. The display reads where the layer is
    # pinned as it draws, so a write landing after the drawing has started moves the layer
    # for the rest of that picture: one frame showing the layer somewhere else, and then it
    # snaps back. Every game has frames that start late, and on those frames this write
    # lands there. A scroll written late is invisible, which is why the scroll registers
    # beside it have never needed this.
    #
    # Holding what the display was told apart from what the program has SINCE SET turns
    # all of that into two comparisons: they differ exactly on the frame the answer moved,
    # which is the frame worth writing on.
    #
    # The scroll of a turning background is part of the same answer: the display is pinned by
    # the turn and the scroll together, so either moving writes both, and neither writes nothing.
    def affine_write_if_changed(name, background)
      told = declare_last_affine_vars(name, background)
      changed = told.map { |now, last| Build.binop(:!=, Build.var_ref(now), Build.var_ref(last)) }
                    .reduce { |either, other| Build.binop(:or, either, other) }
      write = Build.if_(changed, *turn_writes(name, background),
                        *told.map { |now, last| Build.set(last, Build.var_ref(now)) })

      # A background turned inside one scene writes nothing at all while another scene is up:
      # the display has one turning layer and they share it, so a title screen's zoom must
      # not go on distorting the game that took over from it.
      while_any_scene_up(background.scene_gates, write)
    end

    # The angle and the size the display was last told, and the place of a background that scrolls
    # too, each by the variable that holds what the game has now. They are declared here rather than
    # beside the angle and the size themselves because this is the only thing that reads
    # them: a program with no gap between frames writes where the author asked for it and
    # pays for none of this.
    #
    # All start at nought, which is what makes the first frame write whatever else is
    # true — no background is a size of nought, the smallest one anybody can ask for being
    # more than nothing. So the size starts out disagreeing, and the frame that finds it
    # disagreeing is the frame that puts the picture on screen.
    def declare_last_affine_vars(name, background)
      now = { angle: background.angle, size: background.scale }
      now.update(across: background.scroll_x, down: background.scroll_y) if background.scrolls?
      now.to_h do |part, var|
        told = Messages::MadeNames.make(:told_turn, background: name, part: part)
        at_boot(Build.set(told, Build.int(0)))
        ensure_var(told)
        [var, told]
      end
    end

    # Tell the display again how see-through the see-through layer is, once per frame.
    #
    # Only a picture whose amount the game works out needs this — fog that thickens,
    # water that gets murkier as you go down. A number the author wrote is written once
    # at boot and never again, and this puts nothing anywhere.
    #
    # It goes at the frame boundary for the reason the scroll writes do: that gap is the
    # one moment the display is not reading, so the whole picture is drawn at one amount
    # rather than half at each. And it goes first, before the sprites are put where they
    # go, so the frame that is about to be drawn is drawn at the amount this frame has.
    def finalize_layer_blend
      return if @frame_boundaries.empty? || @layers_node.nil?

      # With a see-through layer on more than one screen, which of them the display is
      # mixing changes as the screens take turns, so every one is told again at every
      # boundary and each backend tells only the one on screen.
      layers = @layers_node.see_through
      told = layers.size > 1 ? layers : layers.reject { |layer| fixed_blend_amounts?(layer) }
      return if told.empty?

      @frame_boundaries.each do |wait_node|
        container = wait_node.parent
        at = container&.children&.index(wait_node)
        next if at.nil?

        told.each_with_index do |layer, i|
          added = !layer.split && layer.shows.kind == :int && layer.shows.value == 100
          node = Build.see_through(layer.name, added: added || nil)
          container.children.insert(at + 1 + i, node)
          node.parent = container
        end
      end
    end

    # A layer whose amounts are both numbers the author wrote is told once, at boot.
    def fixed_blend_amounts?(layer)
      [layer.shows, layer.behind].all? { |amount| DSL::Value.fixed_number(amount) }
    end

    # Run every per-frame routine at each frame boundary — once per frame that really
    # passed, which on a program keeping up is once, and on one that overran its frame
    # is twice or three times.
    #
    # That repeat is the whole of the promise. A pass of the game loop is not a frame;
    # it is a frame on a program that fits and two frames on one that does not. So a
    # body called once per pass and described as running every frame quietly runs at
    # half speed on a heavy game, and a fade told to take half a second takes a second
    # and a half. Counting the frames instead is what makes the word mean what it says.
    #
    # One loop around all of them rather than one each, so a late pass replays the frame
    # in order — every routine once, then every routine again — rather than running each
    # routine twice before starting the next.
    #
    # They go at the boundary for the same reason the scroll writes do: that is the
    # gap between frames, the one moment the display is not reading, so whatever they
    # change takes effect on the whole picture rather than half of it. And they go in
    # here rather than where `once_a_frame` was called because such a routine is
    # normally set off by an event — a brick breaking, a life lost — while what it
    # produces has to be applied on every frame after that, including the frames the
    # triggering code does not run on.
    #
    # A program with no frame boundary (no game loop) never calls them at all. That
    # is a real footgun, so a verb built on this wants a guardrail for it — see
    # Effects::Packs::ScreenShake::NeedsGameLoop.
    def finalize_per_frame_routines
      return if @per_frame_routines.empty? || @frame_boundaries.empty?

      ensure_var(IR::Frames::STEP)
      @frame_boundaries.each_with_index do |wait_node, boundary|
        container = wait_node.parent
        at = container&.children&.index(wait_node)
        next if at.nil?

        index = :"__once_a_frame_#{boundary}"
        ensure_var(index)
        calls = per_frame_routines_at(wait_node, boundary).map { |name| Build.call(name) }
        next if calls.empty?

        node = Build.repeat(Build.var_ref(IR::Frames::STEP), index, *calls)
        container.children.insert(at + 1, node)
        node.parent = container
      end
    end

    # The routines to run at the wait +wait_node+, the +boundary+th made. A wait of the setting up
    # made before a `once_a_frame` line does not run its block, as Ruby has no block to run yet. A
    # wait in the game loop or in a routine runs each block, wherever it was declared.
    private def per_frame_routines_at(wait_node, boundary)
      node = wait_node
      while (node = node.parent)
        return @per_frame_routines if %i[loop func on_timer].include?(node.kind)
      end
      @per_frame_routines.select { |name| boundary >= (@per_frame_since&.[](name) || 0) }
    end

    # Routines called once a pass, straight after each frame boundary: work the framework spreads
    # over a game's passes, such as writing a save a piece at a time. Once a pass and not once a
    # frame like the ones above, because what they leave for the game to read — a save that has
    # just finished — has to hold for one whole pass of the game's own code, and a late pass
    # that replayed them would clear it again before the game got to look.
    def finalize_per_pass_routines
      return if @per_pass_routines.empty?

      @frame_boundaries.each do |wait_node|
        container = wait_node.parent
        at = container&.children&.index(wait_node)
        next if at.nil?

        @per_pass_routines.reverse_each do |name|
          node = Build.call(name)
          container.children.insert(at + 1, node)
          node.parent = container
        end
      end
    end

    # Give every "call the routine this variable names" its list of routines: the names that
    # variable can hold, in the order they were numbered.
    #
    # It has to be now rather than where the call was written, and the reason is ordinary
    # program order: a name is one of the set from the first time anything uses it, and a
    # routine's body is built at finalize — so a state set only inside another routine was not
    # known yet. By here every body has been built and the set cannot grow again.
    def finalize_name_dispatches
      @name_dispatches.each { |node, held| node.targets = held.names }
    end

    # Where a `call` of a Symbol is walked in a scene body, after #convert_scene_name_dispatches,
    # its dispatch is completed here. Nothing to do without the plain Ruby compiler.
    def complete_late_scene_names; end

    # The bounds the plain Ruby compiler took of variables are asked of the lines that write them.
    # Nothing to ask without it.
    def complete_bounded_names; end

    # The scene gates now, read from the dispatches built so far (#scan_scene_gates).
    def scene_gates_now = scan_scene_gates
    public :scene_gates_now # asked by RubyCompiler::Choices, between builds

    # The gates of the scenes a game loop walked late picks, known before it is walked.
    # None without the plain Ruby compiler.
    def recorded_loop_gates = {}

    # Nothing to check without the plain Ruby compiler.
    def refuse_loop_gates_unmet!; end

    # A name that picks a scene. `call mode` runs the routine its variable names, and when
    # those names are scenes it is exactly a scene dispatch (a case node) over them — so it is made one, here,
    # before any scene's body is built. Everything that asks which scene a thing belongs to
    # reads case dispatches (a scene's text, sprites and scenery are shown only while it
    # runs; the display is told its layers as it takes over), and it all then works for
    # scenes picked by name with nothing else knowing the difference.
    #
    # Every scene the game declares is given a number now. A name normally gets one the first
    # time it is used, and a scene first named deep inside another scene's body — the walk
    # a menu hands over to — would get one only as that body is built, after this dispatch
    # was fixed. Numbering them all first costs nothing: a number the variable never holds
    # simply never runs its scene.
    def convert_scene_name_dispatches
      scenes = @functions.keys.filter_map { |name| name.to_s.delete_prefix("_scene_").to_sym if name.to_s.start_with?("_scene_") }
      @name_dispatches.reject! do |node, held|
        next false unless node.which.kind == :var_ref && held.names.intersect?(scenes)

        refuse_scene_routine_name_clash!(held.names)
        scenes.each { |scene| held.number_for(scene) }
        @scene_name_sets << held
        clauses = held.names.each_with_index.map { |name, number| [number, :"_scene_#{name}"] }
        dispatch = Build.case_(node.which.name, clauses)
        note_pick_line(dispatch, (@pick_lines || {})[node])
        swap_node(node, dispatch)
        (@dispatches_by_var_name ||= {}.compare_by_identity)[dispatch] = true
        true
      end
    end

    # Was +node+ made of a `call` of a variable (#convert_scene_name_dispatches)?
    private def dispatch_by_var_name?(node) = !!@dispatches_by_var_name&.key?(node)

    def refuse_scene_routine_name_clash!(names)
      both = names.find { |name| @functions.key?(name) && @functions.key?(:"_scene_#{name}") }
      return unless both

      raise ArgumentError, "`call` was given a variable that holds :#{both}, and :#{both} is both a scene " \
                           "and a func, so it cannot tell which to run. To fix this, rename one of them."
    end

    # A variable that picks a scene is the game's screen: each of its names is a scene, shown
    # while the variable holds it. A func among them would be a screen that is not a scene —
    # looked for as a scene and not found, or, when the name first turned up inside a routine's
    # body after the dispatch was made, a value that silently runs nothing. So it is refused,
    # and only once every body is built, since that is when the set of names stops growing.
    #
    # A dispatch whose names held no scene when scenes were picked out is still a plain one, and
    # a scene set inside a routine later joins it there: that is the same mix the other way
    # round, looked for as a func and not found, so it is refused in the same words.
    def refuse_non_scenes_in_scene_dispatch!
      scene = ->(name) { @functions.key?(:"_scene_#{name}") }
      later = @name_dispatches.filter_map { |node, held| held if node.which.kind == :var_ref && held.names.any?(scene) }
      (@scene_name_sets + later).each do |held|
        others = held.names.reject(&scene)
        next if others.empty?

        funcs, missing = others.partition { |name| @functions.key?(name) }
        raise ArgumentError, non_scenes_in_scene_dispatch_message(funcs, missing)
      end
    end

    def non_scenes_in_scene_dispatch_message(funcs, missing)
      listed = ->(list) { list.map { |name| ":#{name}" }.join(", ") }
      found = ["`call` was given a variable that picks a scene."]
      found << "It also holds funcs (#{listed.(funcs)})." unless funcs.empty?
      unless missing.empty?
        found << (missing.one? ? "It also holds #{listed.(missing)}, which is not a scene or a func." :
                                 "It also holds #{listed.(missing)}, which are not scenes or funcs.")
      end
      fixes = []
      fixes << "make each func a scene, or keep the funcs in a variable of their own" unless funcs.empty?
      fixes << "declare each missing name with `scene`, or correct the name where the variable is set" unless missing.empty?
      "#{found.join(' ')} A variable that picks a scene can hold only scenes. To fix this, #{fixes.join('; and ')}."
    end

    # Put +replacement+ where +node+ sits in the tree.
    def swap_node(node, replacement)
      siblings = node.parent.children
      siblings[siblings.index { |child| child.equal?(node) }] = replacement
      replacement.parent = node.parent
      note_statement_replaced(node, replacement)
    end

    # Note a variable on first mention, for the checks that ask which variables a game has
    # (and #variables). Where it is kept is each lowering's business, since each console has
    # memory of its own. Only a Symbol names a variable, so any other operand — a literal, an
    # expression — is ignored: callers can pass a value operand straight through without
    # guarding, and a non-name never notes a phantom entry. (Operand types are already
    # validated upstream at the Value.node_for coercion boundary, so ensure_var needn't gate
    # them.)
    def ensure_var(name)
      return unless name.is_a?(Symbol)

      @variables << name
      @names_made_by_game << name unless @following_number_by_name
    end

    # --- Importing art from image files ---

    # This gem's own source directory. Frames of the call stack under here are
    # framework internals; the first frame outside it is the user's script — which
    # is where a relative image path should be resolved from (see #resolve_asset_path).
    SOURCE_ROOT = __dir__.freeze

    # Turn an image path the user wrote into a real file path. An absolute path is
    # taken as-is. A relative one is resolved *next to the script that named it* —
    # the natural expectation ("hero.png is beside my game") — falling back to the
    # working directory, and finally a plain-language error that names where it
    # looked. (Resolving against the current directory alone is a classic footgun:
    # it works when you run from the project root and mysteriously fails otherwise.)
    def resolve_asset_path(path)
      return path if File.absolute_path?(path) || path.start_with?("/") # "/x" is rooted on Windows too

      dir = caller_script_dir
      if dir
        beside_script = File.expand_path(path, dir)
        return beside_script if File.exist?(beside_script)
      end
      return path if File.exist?(path) # a working-directory-relative path that happens to resolve

      looked = [dir && File.expand_path(path, dir), File.expand_path(path)].compact.uniq
      raise ArgumentError,
            "Cannot find the image #{path.inspect}. Looked at #{looked.map(&:inspect).join(' and ')}. " \
            "Put the image next to your script, or pass a full path."
    end

    # The directory of the nearest caller that isn't framework code — i.e. the user's
    # script — so an asset path can be resolved relative to it. nil if the whole
    # stack is internal (nothing sensible to resolve against).
    def caller_script_dir
      path, = author_frame
      path && File.dirname(path)
    end

    # The file and line of the nearest caller that isn't framework code, or nil. A normal Ruby
    # block is run through `eval`, and such a frame has no absolute path,
    # only the file name it was given.
    #
    # The stack is read a few frames at a time: the author's code is nearest the framework's own, and a backtrace of every
    # frame is costly where the build is deep in the walk of a game.
    def author_frame
      from = 1
      size = AUTHOR_FRAMES_FIRST
      while (frames = caller_locations(from, size)) && !frames.empty?
        frames.each do |loc|
          path = loc.absolute_path || author_eval_path(loc)
          return [path, loc.lineno] if path && !path.start_with?(SOURCE_ROOT)
        end
        from += size
        size *= 2
      end
      nil
    end

    # How many frames #author_frame looks at first, and then twice as many each time.
    AUTHOR_FRAMES_FIRST = 12

    def author_eval_path(loc) = File.exist?(loc.path) ? File.expand_path(loc.path) : nil

    # A sheet cell's pixel size: one number means a square cell, [w, h] a rectangle.
    def sheet_tile_size(name, tile)
      case tile
      when Integer then [tile, tile]
      when Array then tile
      when nil
        raise ArgumentError, "To import #{name} from an image, give tile:. tile: is the size of each cell in pixels."
      else
        raise ArgumentError, "tile: must be a number (square) or [width, height]. You gave #{Messages::PlainWords.words_for_given(tile)}."
      end
    end

    # Where a cell sits in a sheet grid: [column, row], or a single number counting
    # cells left-to-right then top-to-bottom. +label+ names it in any error.
    def sheet_cell_at(label, where, cols)
      case where
      when Array then where
      when Integer then [where % cols, where / cols]
      else raise ArgumentError, "#{label} must be a cell number or [column, row]. You gave #{Messages::PlainWords.words_for_given(where)}."
      end
    end

    # A table given a slot of the data pack takes the slot's width and sign. A width or sign the
    # line gives as well must be the slot's, since two answers to one question are a mistake.
    def refuse_table_unlike_slot!(name, handle, width, signed)
      layout = handle.layout
      return if (width.nil? || width == layout.width) && (signed.nil? || signed == layout.signed)

      raise ArgumentError, "table #{name.inspect} reads slot :#{layout.name}. The slot holds #{layout.width.inspect} " \
                           "numbers with signed: #{layout.signed}. The table line gives width: #{width.inspect} and " \
                           "signed: #{signed.inspect}. If a table reads a slot, the slot sets the width and the sign. " \
                           "Remove width: and signed: from the table line."
    end

    # A table's values must be a non-empty array of whole numbers.
    def validate_table_values!(name, values)
      unless values.is_a?(Array) && !values.empty?
        raise ArgumentError, "table #{name.inspect} needs a non-empty array of numbers."
      end
      unless values.all?(Numeric)
        raise ArgumentError,
              "table #{name.inspect} can hold numbers only. You gave #{values.find { |v| !v.is_a?(Numeric) }.inspect}."
      end
      values
    end

    # How many fraction bits a table's values carry: a table with a Float anywhere in
    # it holds numbers with a fraction, and every read from it hands back a value that
    # carries it. This is what lets a sine table be written as plain trigonometry — the
    # scaling that used to be spelled out in the table's own definition is done here.
    def table_fraction_bits(values)
      DSL::Fraction::DEFAULT_BITS if values.any?(Float)
    end

    # Every value must fit the element width. A value that does not fit would be
    # cut down silently on the console, so stop the build and name the fix.
    def check_table_values_fit!(name, values, width, signed)
      bytes = Build::ELEMENT_BYTES.fetch(width) do
        raise ArgumentError, "table #{name.inspect} width must be :byte, :half, or :word. You gave #{width.inspect}."
      end
      bits = bytes * 8
      low, high = signed ? [-(1 << (bits - 1)), (1 << (bits - 1)) - 1] : [0, (1 << bits) - 1]
      bad = values.find { |value| value < low || value > high }
      return unless bad

      kind = signed ? "signed" : "unsigned"
      raise ArgumentError,
            "table #{name.inspect} has the value #{bad}. It does not fit a #{kind} :#{width} element " \
            "(range #{low} to #{high}). Use a wider width, or make the values smaller."
    end

    # --- IR tree construction ---

    # Note that the game wrote +verb+, for a verb that is written in other verbs and leaves no step
    # of its own (IR::Nodes::Program#verbs_written). Called by the verb itself, first thing.
    def note_verb_written(verb)
      @program.verbs_written = [*@program.verbs_written, verb] unless @program.verbs_written&.include?(verb)
      note_verb_site(verb)
    end

    # Keeps the line being built, and the routine that holds it, as one that writes +verb+.
    def note_verb_site(verb)
      site = IR::Nodes::Program::VerbSite.new(routine: open_routine_name, line: caller_source_location)
      sites = @program.verb_sites.fetch(verb, [])
      @program.verb_sites = @program.verb_sites.merge(verb => [*sites, site]) unless sites.include?(site)
    end

    # The routine that holds the line being built, or nil where it runs whatever the game calls.
    private def open_routine_name
      holder = @container_stack.reverse_each.find { |node| %i[func on_timer scroll_rows].include?(node.kind) }
      holder.name if holder&.kind == :func
    end

    # Attach a freshly built IR node to the open container and return it — the route
    # every flat DSL verb takes, so it's also where an open `layer` block gets its say
    # about what was just written.
    def record(node)
      place_in_layer(node)
      attach(node)
      note_later_reader(node)
      node
    end

    # Keeps what +node+ reads after it has run (IR::LaterReads), where it does, for a build that
    # asks part way through: the plain Ruby compiler, before it gives a finished call's variables
    # to another.
    def note_later_reader(node)
      return unless IR::LaterReads.reader?(node)

      names = IR::LaterReads.names_in(node)
      (@later_readers ||= {}.compare_by_identity)[node] = names
      (@later_read_names ||= Set.new).merge(names)
    end

    # Does a line recorded so far read the variable +name+ after it has run?
    def read_later?(name) = @later_read_names&.include?(name) || false

    # Runs the block, which declares a table or a picture where a line of the game first asks for
    # it, and returns what the block returns.
    #
    # Whatever asked keeps what it was given and does not ask again, but the walk of the asking
    # line can be taken back (RubyCompiler::PerFrameVerbs#undo_to) and the declaration with it.
    # #restore_pinned_declarations puts such a one back.
    def pin_declarations
      children = @container_stack.last.children
      before = children.size
      asked = yield
      @pinned_declarations.concat(children.drop(before).select { |node| %i[table bitmap].include?(node.kind) })
      asked
    end

    # A table declared where a line of the game first asks for it (#pin_declarations). The
    # handles ask through this one call rather than with a block, since the plain Ruby compiler
    # walks their code.
    public def declare_pinned_table(name, values, width:, signed: nil) # :nodoc:
      pin_declarations { table(name, values, width: width, signed: signed) }
    end

    # Puts back each declaration of #pin_declarations that the program no longer holds, at the
    # end of it. A backend reads every declaration before it runs or builds anything, so where
    # one stands does not matter.
    def restore_pinned_declarations
      return if @pinned_declarations.empty?

      held = {}.compare_by_identity
      @program.walk { |node| held[node] = true }
      @pinned_declarations.each { |node| @program.add_child(node) unless held.key?(node) }
    end
    private :restore_pinned_declarations

    # Put a node in the open container. Stamp it with the DSL call site that built it
    # (unless it already carries one), so a later guardrail finding can point the
    # author straight at the line.
    def attach(node)
      refuse_statement_in_scene_setup!(node)
      node.source ||= caller_source_location
      container = @container_stack.last
      refuse_endless_recording!(node) if container.children.size >= MOST_STATEMENTS_IN_ONE_PLACE
      container.add_child(node)
      node
    end

    # Says the copy +name+, made fresh for one value, is written by one statement alone. A pose
    # picked by it needs no range check where its one `set` reads a table of poses (see
    # Sprites#hidden_copy_source), so a second write of it, wherever it is added, is a fault in the
    # build, which #refuse_repeat_write_to_single_write! raises when the program is finished.
    # An internal hook of RubyCompiler::Order.
    public def note_single_write(name) = (@single_write_names ||= Set.new) << name

    # Is +name+ a copy noted by #note_single_write? An internal hook of the sprite verbs.
    public def single_write?(name) = !@single_write_names.nil? && @single_write_names.include?(name)

    # Says the statement +reset+ gives a copy noted by #note_single_write its starting number
    # before the write the copy is made for, so #refuse_repeat_write_to_single_write! leaves it
    # out. An internal hook of a light's shape (#start_own_variables_every_row).
    public def note_not_a_second_write(reset)
      (@resets_before_single_write ||= {}.compare_by_identity)[reset] = true
    end

    # Raises where a copy noted by #note_single_write is written more than once in the finished
    # program, however the second write got into the tree.
    def refuse_repeat_write_to_single_write!
      return if @single_write_names.nil? || @single_write_names.empty?

      # A node the walk reaches by more than one route counts once. A light shape's reset of the
      # copy (#note_not_a_second_write) is not counted: it puts the number back before the
      # shape's own write, and no read comes between them.
      writes = Hash.new(0)
      @program.walk.uniq(&:object_id).each do |node|
        next if @resets_before_single_write&.key?(node)

        IR::Movement.written_by(node).each { |name| writes[name] += 1 }
      end
      twice = @single_write_names.select { |name| writes[name] > 1 }
      return if twice.empty?

      raise BuildError, "The build wrote #{twice.map { |name| ":#{name}" }.join(', ')} more than once, " \
                        "and each is a copy that is made to be written once. This is a fault in VBlank, " \
                        "not in the game."
    end

    # Raises where a `game_loop` is written in a routine that runs once a frame or from an interrupt
    # (`once_a_frame`, `each_pass`, a timer's `on_tick`), or in a `func` or a scene it calls,
    # directly, through other routines, or by a name picked as the game runs. A loop there never
    # ends, so the game goes on no further than the frame boundary or the interrupt that ran it.
    def refuse_nested_game_loop!
      each_per_frame_root do |verb, root, funcs|
        found = routine_holding(root, funcs) { |node| node.kind == :loop }
        raise BuildError, nested_game_loop_message(verb, root, *found) if found
      end
    end

    # Leaves out the waits of each func a timer's `on_tick` calls, directly or through others,
    # that would be left out written in the handler itself. A handler is no pass of the loop, and
    # a wait in one that ticks again before the wait ends never comes back. A func has one body,
    # so the loop's calls of it do not wait either.
    def drop_waits_in_handler_funcs
      return if @handler_droppable_waits.empty?

      finalize_name_dispatches # a call by a picked name says which funcs only after this
      funcs = @program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
      reached = {}.compare_by_identity
      @program.walk.select { |node| node.kind == :on_timer }.each do |handler|
        each_routine_reached(handler, funcs) { |routine| routine.walk.each { |node| reached[node] = true } }
      end
      @handler_droppable_waits.each { |boundary| drop_frame_boundary(boundary) if reached[boundary.wait_node] }
    end
    private :drop_waits_in_handler_funcs

    # Takes +boundary+ out of the program, and out of each list the finalize passes read it from.
    def drop_frame_boundary(boundary)
      nodes = identity_set([boundary.wait_node, boundary.present_node])
      boundary.wait_node.parent.children.reject! { |node| nodes[node] }
      forget_frame_boundaries(nodes)
      @dropped_handler_syncs += 1
    end
    private :drop_frame_boundary

    # Takes the frame boundaries made of +nodes+, a set by identity, out of each list the finalize
    # passes read them from.
    def forget_frame_boundaries(nodes)
      @sprite_repaints.reject! { |wait_node, _| nodes[wait_node] }
      @frame_boundaries.reject! { |wait_node| nodes[wait_node] }
      @present_nodes.reject! { |node| nodes[node] }
    end
    private :forget_frame_boundaries

    # Raises where a `wait_vblank` is in a `once_a_frame` or `each_pass` block, or in a routine one
    # calls. Both run after each wait for the screen, so a wait there runs the block again from
    # inside itself, without end. `hold_frame` starts neither, and a timer's `on_tick` is not run
    # by a wait, so both of those are allowed.
    def refuse_wait_in_per_frame_routines!
      boundaries = identity_set(@frame_boundaries)
      each_per_frame_root do |verb, root, funcs|
        next if verb == :on_tick

        found = routine_holding(root, funcs) { |node| boundaries[node] }
        raise BuildError, wait_in_per_frame_routine_message(verb, root, *found) if found
      end
    end

    def identity_set(nodes)
      set = {}.compare_by_identity
      nodes.each { |node| set[node] = true }
      set
    end
    private :identity_set

    # Notes each func that waits each time it runs and that a game loop or a scene calls on every
    # pass, straight in its body or through another func called the same way. Its wait and the
    # loop's own make two frames a pass.
    def note_waits_every_pass
      return unless @has_paced_loop

      funcs = @program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
      boundaries = identity_set(@frame_boundaries)
      scenes = funcs.values.select { |func| scene_routine_name?(func.name) }
      queue = (@program.walk.select { |node| node.kind == :loop } + scenes).flat_map(&:children)
      seen = {}.compare_by_identity
      until queue.empty?
        statement = queue.shift
        next unless statement.kind == :call

        func = funcs[statement.target]
        next if !func || seen[func] || scene_routine_name?(func.name)

        seen[func] = true
        wait = func.children.find { |node| boundaries[node] }
        @waits_every_pass << WaitEveryPass.new(routine: func.name, node: wait) if wait
        queue.concat(func.children)
      end
    end

    # Is +name+ a scene's routine, one `scene` made or a func the loop's `case` picks?
    def scene_routine_name?(name) = @scene_gates.key?(name) || !!@scene_routines&.key?(name)
    private :scene_routine_name?

    # Yields each block of `once_a_frame`, `each_pass` and `on_tick` as its verb, its node and the
    # routines by name.
    def each_per_frame_root
      funcs = @program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
      roots = @per_frame_routines.map { |name| [:once_a_frame, funcs[name]] } +
              @per_pass_routines.map { |name| [:each_pass, funcs[name]] } +
              @program.walk.select { |node| node.kind == :on_timer }.map { |node| [:on_tick, node] }
      roots.each { |verb, root| yield(verb, root, funcs) if root }
    end

    PER_FRAME_VERB_RUNS = { once_a_frame: "once each frame", each_pass: "once each pass",
                            on_tick: "each time the timer ticks" }.freeze

    # The words for a `game_loop` in the `once_a_frame`, `each_pass` or `on_tick` block +root+, or
    # in +holder+, a func or scene it calls. +loop_node+ is the loop, which knows the line the game
    # wrote it on.
    def nested_game_loop_message(verb, root, holder, loop_node)
      inside = inside_per_frame_words(verb, root, holder)
      "#{source_prefix(loop_node)}A game_loop cannot run #{inside}. #{verb} runs #{PER_FRAME_VERB_RUNS.fetch(verb)}, " \
        "so a loop in it stops the game. Move the loop into the game loop, or into a scene " \
        "that the game loop calls."
    end

    # The words for a `wait_vblank` in the `once_a_frame` or `each_pass` block +root+, or in
    # +holder+, a func or scene it calls.
    def wait_in_per_frame_routine_message(verb, root, holder, wait_node)
      "#{source_prefix(wait_node)}A `wait_vblank` cannot run #{inside_per_frame_words(verb, root, holder)}. #{verb} runs " \
        "after each wait for the screen, so this wait starts it again before it ends. To make " \
        "the pass take one more frame, use `hold_frame`."
    end

    # "file.rb:12: " for the line that wrote +node+, or nothing where the build does not know it.
    def source_prefix(node) = node.source ? "#{node.source}: " : ""
    private :source_prefix

    # Where +holder+ is, seen from the verb whose block +root+ is: in the block, or in a routine
    # it calls.
    def inside_per_frame_words(verb, root, holder)
      return "inside #{verb}" if holder.equal?(root) || holder.name.to_s.start_with?("__")

      "inside #{routine_words(holder.name)}, which #{verb} calls"
    end

    # How a message names the routine +name+: a scene by its own name, a func by its name.
    def routine_words(name)
      name.to_s.start_with?("_scene_") ? "the scene :#{name.to_s.delete_prefix('_scene_')}" : ":#{name}"
    end

    # The first of +root+ and the routines it calls, directly or through others, whose own
    # statements hold a node the block answers true for, as [routine, node], or nil. Every node
    # knows which routines it calls (a `call`, a scene dispatch, a call picked as the game runs).
    def routine_holding(root, funcs, &wanted)
      each_routine_reached(root, funcs) do |routine|
        routine.children.each do |child|
          found = child.walk.find(&wanted)
          return [routine, found] if found
        end
      end
      nil
    end

    # Yields +root+ and each routine it calls, directly or through others, once each.
    def each_routine_reached(root, funcs)
      seen = {}.compare_by_identity
      queue = [root]
      until queue.empty?
        routine = queue.shift
        next if seen[routine]

        seen[routine] = true
        yield routine
        routine.walk.each { |node| node.callees.each { |name| funcs[name] && queue << funcs[name] } }
      end
    end
    private :each_routine_reached

    # Most statements one place (the program, a loop, a branch) can hold. Past it, something
    # records without end: a Ruby `while` in setup, whose test is a number or a test the game works
    # out. Ruby counts those as true, so the loop never stops and each turn adds a statement.
    MOST_STATEMENTS_IN_ONE_PLACE = 1_000_000

    def refuse_endless_recording!(node)
      raise BuildError, "#{node.source}: This place already holds #{MOST_STATEMENTS_IN_ONE_PLACE} statements, and a " \
                        "loop here never ends. In Ruby, a test the game works out, such as `row < rows` where " \
                        "game code changes `rows`, is always true, so a `while` on it never stops while the game is built. " \
                        "To fix this, write the loop inside `game_loop`, or count with a plain Ruby number."
    end

    # The user's call site that led here — "hero.rb:42", the nearest caller that
    # isn't framework code — for diagnostics. nil if the whole stack is internal.
    def caller_source_location
      return @walked_source if @walked_source

      path, line = author_frame
      path && "#{File.basename(path)}:#{line}"
    end

    # Build a container node, attach it, and keep it open while the block runs so
    # nested statements land inside it — then close it. The block-taking control
    # methods (loops, conditionals, func bodies) use this.
    #
    # A block that raises can leave a test it opened a step at a time (#open_branch, the compiler's
    # `if`) open inside this one, so the stacks go back to how they were before this container. A
    # builder made by hand stays the thread's current game after the error (Builder::Session), and
    # with a container left open it would record whatever plain Ruby later runs on that thread as
    # game code.
    def push_container(node)
      refuse_game_test_in_scene_setup!(node)
      record(node)
      depth = @container_stack.length
      shown_depth = @shown_while.length
      @container_stack.push(node)
      # A test the block is written under is also a test anything declared in the block is
      # only shown under (see #gated_by_open_conditions) — the same statement reads both ways, and a
      # thing the framework redraws for you every frame has no other way to hear about it.
      @shown_while.push(node.cond) if node.kind == :if
      begin
        yield
      rescue Exception # rubocop:disable Lint/RescueException -- put the stacks back for any error, then raise it again
        @container_stack.slice!(depth..)
        @shown_while.slice!(shown_depth..)
        raise
      ensure
        # The block's end, a `throw` or a `break` closes this container alone.
        unless @container_stack.length == depth
          @shown_while.pop if node.kind == :if
          @container_stack.pop
        end
      end
    end

    # Run a DSL block (a game loop body, a func body…) at the current build
    # point. It runs in the block's own context, not instance_eval'd onto the builder,
    # so its `self` stays wherever the block was written: this builder at the top level
    # (where these blocks live inside VBlank.build's instance_eval, so `self` already
    # is the builder), or a plain Ruby object when a game is split across files — there
    # the block still sees that object's @ivars, while its bare verbs resolve against the
    # build it was handed (see examples/shmup). +args+ pass through to a block that takes them (a loop
    # index). Sub-DSLs with their own vocabulary — `entry`, `font`, `song` —
    # keep instance_eval instead, since their blocks speak a different verb set.
    def run_block(*args)
      yield(*args)
    end

    # Low-level entry context for raw instruction emission.
    # Collects the raw ARM emitted inside an `entry` block into a byte string,
    # which becomes a raw IR node the backend appends verbatim.
    class EntryContext
      attr_reader :bytes

      def initialize
        @bytes = +"".b
      end

      def loop_forever
        @bytes << IR::Backends::GBA::ASM.loop_forever
      end

      def nop
        @bytes << IR::Backends::GBA::ASM.nop
      end
    end
  end
end
