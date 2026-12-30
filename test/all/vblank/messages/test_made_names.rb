# frozen_string_literal: true

require "test_helper"
require "ractor_workers"

# The names the build makes up for routines and variables nobody wrote — a save record's
# routines, the save machinery's own, a font's digit routine, a scene's sprite routine — and
# what a report calls each one. Made and read back through one table, so these ask the table
# itself: no build is needed to find out whether two names can meet.
class TestMadeNames < Minitest::Test
  include RactorWorkers

  MadeNames = VBlank::Messages::MadeNames

  # One set of parts for every kind of name, as the build would hand them over.
  SAMPLES = {
    save_record: { record: :file, piece: :save },
    save_directory: { record: :file, kept: :hearts },
    save_table: { column: :key },
    save_places: { piece: :all },
    save_jobs: { piece: :step },
    digit_routine: { font: :tiny },
    buffered_digit_routine: { font: :tiny },
    scene_sprites: { scene: :playing },
    sprites_in_turn: { part: :take_off },
    scene_rows_hidden_for: { state: :where },
    scene_rows_hide: { state: :where },
    scene_loop_work: { scene: :playing, number: 2 },
    routine_piece: { place: "3_else_0_then", routine: :_scene_playing },
    still_sprites: {},
    held_sprite_table: {},
    scene_sprite_colors: {},
    number_digits: {},
    number_digits_of: { form: :spaced, count: 2 },
    number_digits_shared: { form: :bare_zeros, count: 3, part: :value },
    number_digits_part: { number: 1, part: :shown },
    words_scene_check: { number: 1 },
    words_part: { part: :shown, number: 1 },
    picture_groups: { set: :rooms },
    see_through_amounts: { layer: :rays },
    pool_stacking: { pool: :guard },
    pool_field: { pool: :guard, field: :hp },
    pool_part: { pool: :guard, part: :active },
    list_fill_routine: {},
    list_copy_routine: {},
    setup_fill: { list: :trail },
    pose_rows: { number: 2 },
    told_turn: { background: :field, part: :size },
    set_swap: { background: :ground },
    set_swap_in_scene: { background: :ground, scene: :cave },
    shared_rooms: { number: 0, part: :take },
    view_along_map: { background: :ground },
    view_along_map_in_scene: { background: :ground, scene: :cave },
    map_cell_write: { background: :ground },
    map_cell_write_in_scene: { background: :ground, scene: :cave },
    tile_run_tile: { run: :box, number: 3 },
    tile_run_pending: { number: 0 },
    tile_run_pixels: { run: :box, part: :items },
    fixed_faces: { number: 0 },
    painted_copies: {},
    canvas_part: { canvas: :box, part: :pixel },
    unpacking_part: { part: :lz77 },
    canvas_font: { font: :tiny, part: :rows },
    list_text_part: { number: 1, part: :line },
    text_points_routine: {},
    buffered_text_points_routine: {},
    tile_pictures_part: { group: :water, part: :shown },
    sprite_tiles_source: { picture: :great_ball },
    draw_order: { number: 1, part: :sort },
    saved_number: { variable: :depth },
    array_sort: { array: :scores, line: "12", order: "y_up_x_down" },
    start_over: { part: :play },
    setup_start_over: { part: :play, number: 1 },
    setup_phase: {},
    start_table: { number: 0 },
    held_tiles: {},
    held_tiles_drop: {},
    place_part: { place: :cube, part: :draw },
    start_list: { list: :row },
    viewer_part: { viewer: :eye, part: :ahead_z },
    viewer_sines: {},
    viewer_angles: { part: :table },
    picked_cells: { number: 2 },
    blit_routine: { form: "see_through" },
    object_room_search: { part: :freed, room: :ball_room },
    color_face: { color: 31 },
    lit_shape_color: { color: 31 },
    mixed_color_face: { color: 31, near: 4, far: 12 },
    mixed_lit_shape_color: { color: 31, near: 4, far: 12 },
    run_part: { part: :record_1 },
  }.freeze

  def test_every_kind_of_name_is_in_the_samples
    assert_equal MadeNames.kinds.sort, SAMPLES.keys.sort
  end

  def test_a_made_name_reads_back_as_the_kind_and_parts_it_was_made_from
    SAMPLES.each do |kind, parts|
      name = MadeNames.make(kind, **parts)
      assert_equal [kind, parts.transform_values(&:to_s)], MadeNames.read(name), name.inspect
    end
  end

  def test_a_routine_the_build_made_is_said_in_the_authors_own_terms
    said = {
      MadeNames.make(:save_record, record: :file, piece: :save) => "saving save_data :file",
      MadeNames.make(:save_record, record: :jobs, piece: :load) => "loading save_data :jobs",
      MadeNames.make(:save_places, piece: :all) => "finding where each save_data record lives in save memory",
      MadeNames.make(:save_jobs, piece: :tick) => "keeping the save_data saves in line",
      MadeNames.make(:digit_routine, font: :tiny) => "drawing a draw_number's digits (:tiny)",
      MadeNames.make(:buffered_digit_routine, font: :tiny) => "drawing a draw_number's digits (:tiny)",
      MadeNames.make(:scene_sprites, scene: :playing) => "moving the sprites of scene :playing",
      MadeNames.make(:sprites_in_turn, part: :take_off) => "taking sprites off while one behind them changes",
      MadeNames.make(:sprites_in_turn, part: :take_off_tiled) => "taking sprites off while one behind them changes",
      MadeNames.make(:sprites_in_turn, part: :put_back) => "putting sprites back in front of one that changed",
      MadeNames.make(:sprites_in_turn, part: :touch_tiled) => "finding the sprites in front of one that changes",
      MadeNames.make(:sprites_in_turn, part: :cover_spr2_drawn) => "painting one sprite",
      MadeNames.make(:still_sprites) => "writing the sprites nothing moves",
      MadeNames.make(:scene_sprite_colors) => "sending the sprite colors of the scene that takes over",
      MadeNames.make(:picture_groups, set: :rooms) => "bringing in the pictures of picture_groups :rooms",
      MadeNames.make(:see_through_amounts, layer: :rays) => "telling the display how see-through layer :rays is",
      MadeNames.make(:start_over, part: :play) => "putting part :play back as declared, for a new game",
      MadeNames.make(:pool_stacking, pool: :guard) => "putting the sprites of pool :guard oldest in front",
      MadeNames.make(:draw_order, number: 1, part: :sort) => "putting the sprites of draw_in_order #1 in order",
      MadeNames.make(:set_swap, background: :ground) => "bringing background :ground another set of tiles",
      MadeNames.make(:view_along_map, background: :ground) => "bringing the view of background :ground along its map",
      MadeNames.make(:set_swap_in_scene, background: :ground, scene: :cave) =>
        "bringing background :ground of the scene :cave another set of tiles",
      MadeNames.make(:view_along_map_in_scene, background: :ground, scene: :cave) =>
        "bringing the view of background :ground of the scene :cave along its map",
      MadeNames.make(:map_cell_write, background: :ground) => "changing a cell of the map of background :ground",
      MadeNames.make(:map_cell_write_in_scene, background: :ground, scene: :cave) =>
        "changing a cell of the map of background :ground of the scene :cave",
      MadeNames.make(:shared_rooms, number: 0, part: :take) => "giving a sprite a room in sprite memory for the pose it shows",
      MadeNames.make(:shared_rooms, number: 0, part: :let_go) => "taking back the room of a sprite that is not shown",
      MadeNames.make(:pool_part, pool: :guard, part: :remove) => "removing an instance of pool :guard",
      MadeNames.make(:pool_part, pool: :guard_walk, part: :unlink) => "taking an instance of pool :guard_walk out of its order",
      MadeNames.make(:run_part, part: :draw) => "drawing the shapes draw_place sorts, farthest first",
      MadeNames.make(:run_part, part: :record_11) => "noting a shape for draw_place to draw in its turn",
      MadeNames.make(:run_part, part: :viewer_1) => "starting a new sort where draw_place is given another viewer",
      MadeNames.make(:setup_fill, list: :trail) => "filling list :trail a push at a time, before the game loop",
      MadeNames.make(:setup_fill, list: MadeNames.make(:pool_part, pool: :guard, part: :free)) =>
        "filling pool :guard a push at a time, before the game loop",
    }
    said.each { |name, words| assert_equal words, MadeNames.words_for_made_name(name), name.inspect }
    assert_nil MadeNames.words_for_made_name(:jump), "a routine the author named is not one of these"
  end

  # A build in a Ractor worker words its routines as one on the main Ractor does, every kind of
  # them: a report names them while a build places them, in whichever Ractor builds.
  def test_every_kind_is_worded_alike_in_another_ractor
    names = Ractor.make_shareable(SAMPLES.map { |kind, parts| MadeNames.make(kind, **parts) })
    here = names.map { |name| MadeNames.words_for_made_name(name) }

    there = without_the_experimental_warning do
      value_raising_its_cause(Ractor.new(names) { |all| all.map { |name| MadeNames.words_for_made_name(name) } })
    end

    assert_equal here, there
  end

  # The parts a game chooses — a record's name, a font's, a scene's — spelled to run into
  # the framework's own words and into each other's. However they are chosen, no two names
  # made from them are the same name.
  AWKWARD = %i[file jobs places table buffered buffered_tiny tiny playing playing_up up step
               save all key x x_step active field_x].freeze

  # A pool's field and the pool's own list of the same name, and the lists of two pools whose
  # names and fields spell the same words.
  def test_a_pools_field_is_never_the_pools_own_list_or_another_pools
    own = MadeNames.make(:pool_part, pool: :guard, part: :frame)
    field = MadeNames.make(:pool_field, pool: :guard, field: :frame)
    refute_equal own, field

    assert_equal [:pool_field, { pool: "guard", field: "walk__x" }],
                 MadeNames.read(MadeNames.make(:pool_field, pool: :guard, field: :walk__x))
    assert_equal [:pool_part, { pool: "guard_walk", part: "walk1_at" }],
                 MadeNames.read(MadeNames.make(:pool_part, pool: :guard_walk, part: :walk1_at))
  end

  # A report or an error names a list the build made up by what the author declared: a
  # record, a canvas, an order, a pool. The save machinery's own records read as what they are.
  def test_a_made_up_list_is_said_as_what_the_author_declared
    said = ->(kind, **parts) { MadeNames.collection_words(MadeNames.make(kind, **parts)) }

    assert_equal "pool :guard", said.call(:pool_field, pool: :guard, field: :x)
    assert_equal "save_data :file", said.call(:save_record, record: "file", piece: "stage")
    assert_equal "the save_var numbers",
                 said.call(:save_record, record: VBlank::IR::SaveLayout::SAVE_VAR_RECORD, piece: "stage")
    assert_equal "the save_data bookkeeping", said.call(:save_record, record: "__table", piece: "stage")
    assert_equal "canvas :board", said.call(:canvas_part, canvas: :board, part: :pixels)
    assert_equal "draw_in_order #2", said.call(:draw_order, number: 2, part: :keys)
    assert_equal "list :trail", MadeNames.collection_words(:trail)
    assert_equal "the faces draw_place keeps to draw farthest first", said.call(:run_part, part: :keys)
  end

  # The framework's own records are known by their exact names, so another one it may add, named
  # with an underscore as they are, is never taken for the save_vars' record.
  def test_only_the_frameworks_own_records_read_as_its_own
    assert_equal "save_data :_extra",
                 MadeNames.collection_words(MadeNames.make(:save_record, record: "_extra", piece: "stage"))
  end

  # A run's names are a part, some with a number, and a list held for a shape's line is named by
  # the shape and a part. A shape can be called whatever a run's part is called.
  def test_a_runs_names_are_never_one_another_or_a_shapes
    parts = %i[draw record_1 record_11 viewer_1 viewer_11 held lines held_faces]
    shapes = %i[run run_record record record_1 viewer held].product(%i[draw lines held_faces held_slots])
    names = parts.map { MadeNames.make(:run_part, part: _1) } +
            shapes.map { |place, part| MadeNames.make(:place_part, place: place, part: part) }

    assert_equal names.uniq, names
    assert_equal [:run_part, { part: "record_11" }], MadeNames.read(MadeNames.make(:run_part, part: :record_11))
    assert_equal [:place_part, { place: "run", part: "held_faces" }],
                 MadeNames.read(MadeNames.make(:place_part, place: :run, part: :held_faces))
  end

  def test_a_pool_name_cannot_end_its_own_names_early
    %i[guard guard_walk _guard g].each { |name| assert_match MadeNames::POOL_NAME, name.to_s }
    %i[guard_ guard__walk __guard _].each { |name| refute_match MadeNames::POOL_NAME, name.to_s }
  end

  def test_no_two_names_made_from_different_parts_are_the_same
    made = {}
    MadeNames.kinds.each do |kind|
      part_names = SAMPLES.fetch(kind).keys
      AWKWARD.repeated_permutation(part_names.size).each do |values|
        parts = part_names.zip(values).to_h
        name = MadeNames.make(kind, **parts)
        other = made[name]
        assert_nil other, "#{name.inspect} is made both from #{other.inspect} and from #{[kind, parts].inspect}"
        made[name] = [kind, parts]
      end
    end
  end
end
