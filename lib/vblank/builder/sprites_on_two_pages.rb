# frozen_string_literal: true

module VBlank
  class Builder
    # Sprites painted on a tear-free screen, which keeps two pictures and shows them in turn.
    #--
    # A concern of Builder. A painted sprite is rubbed out before it is drawn again, from what it
    # noted as it was drawn: whether it is on the picture, where, and the pixels it covered. On a
    # tear-free screen (`screen :bitmap, tear_free: true`) the two pages trade places at each wait
    # for the screen, so the page a pass draws on was last drawn on two passes ago. One set of notes
    # is of the other page: rubbing out by it leaves the sprite where it stood on this one, for good
    # once it rests, and puts pixels of one page on the other.
    #
    # So there each sprite keeps a set of notes for each page. The set of the page being drawn on
    # is in the variables every statement of the sprite's already reads (DSL::Sprite), with the
    # other page's beside it. The two sets trade places as the pages do, straight after each wait.
    # The pixels stay where they are: which of a sprite's two patches is this page's is a number
    # that changes at each trade.
    #
    # A console that keeps one picture all the same (Console::Description#painted_pages), and a game
    # with no tear-free screen, have none of this.
    #++
    module SpritesOnTwoPages
      # Which of each sprite's two patches is of the page being drawn on, 0 or 1.
      PATCH_IN_USE = :__sprites_patch_in_use  # :nodoc:

      # A note on its way from one set to the other.
      NOTE_TRADED = :__sprites_note_traded  # :nodoc:

      # How many pages the current screen has: 1, 2, or 0 for a screen drawn from tiles, which no
      # sprite is painted on. Kept only by a game whose screens are not all tear-free.
      SCREEN_PAGE_COUNT = :__sprites_screen_page_count  # :nodoc:

      private

      # Have each `show` wait for the sprite to be off the page being drawn on. Runs before the
      # passes that write round what a `show` paints.
      def finalize_shows_on_two_pages
        @sprites.each(&:show_only_off_picture) if sprites_on_two_pages?
      end

      # Give each painted sprite its notes of the other page. Runs once every statement that paints
      # a sprite, waits for the screen or calls a routine is in the program, and goes in ahead of
      # what else runs after a wait, a `once_a_frame` block among it, which can hide a sprite.
      def finalize_sprite_pages
        return if @sprites.empty? || !sprites_on_two_pages?

        ticks = @program.walk.select { |node| node.kind == :on_timer && paints_sprites?(node) }
        waits = @program.walk.select { |node| node.kind == :wait_vblank }
        others = @sprites.flat_map(&:painting_notes).map { |name| other_page(name) }
        [PATCH_IN_USE, *others].each { |name| start_at_boot(name, 0) }
        ensure_var(NOTE_TRADED)
        keep_patch_for_each_page
        track_screen_page_count unless two_pages_from_first_wait?
        waits.each { |wait| insert_beside(wait, 1, trade_notes_nodes) }
        ticks.each { |tick| trade_notes_around(tick) }
      end

      def sprites_on_two_pages?
        @program.described_console.painted_pages == 2 &&
          @program.walk.any? { |node| node.kind == :screen && node.buffered }
      end

      # Can what the timer runs at a tick paint a sprite or rub one out, or change the screen?
      def paints_sprites?(tick)
        notes = @sprites.flat_map(&:painting_notes).to_set
        funcs = @program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
        roots = [tick, *funcs.values_at(*IR::Reach.routines_called_from(@program, [tick]))]
        IR::Reach.statements_from(*roots).any? do |node|
          %i[save_region restore_region screen].include?(node.kind) || (node.kind == :set && notes.include?(node.var))
        end
      end

      # A timer ticks inside the wait, with the pages traded and the notes not yet. So a tick that
      # paints sprites trades the notes first, and back after, for the trade that follows the wait.
      def trade_notes_around(tick)
        trade_notes_nodes.reverse_each { |node| tick.insert_child(0, node) }
        trade_notes_nodes.each { |node| tick.add_child(node) }
      end

      # The two sets of notes traded, where the pages are.
      def trade_notes_nodes
        trade = [*@sprites.flat_map { |sprite| trade_notes_of(sprite) },
                 Build.set(PATCH_IN_USE, Build.binop(:-, Build.int(1), Build.var_ref(PATCH_IN_USE)))]
        @screen_page_count_tracked ? [Build.if_(screen_page_count_is(2), *trade)] : trade
      end

      # Each carries the line the sprite was declared on, as its repaint does.
      def trade_notes_of(sprite)
        sprite.painting_notes.flat_map do |note|
          other = other_page(note)
          [Build.copy(NOTE_TRADED, note), Build.copy(note, other), Build.copy(other, NOTE_TRADED)]
        end.each { |node| node.default_source!(sprite.source) }
      end

      # The name of what is kept for the other page beside +name+: a note, or a patch.
      def other_page(name) = :"#{name}_other_page"

      # A second patch for each sprite, and each statement that saves or puts back what is under one
      # picking the patch of the page being drawn on.
      def keep_patch_for_each_page
        others = @sprites.to_h { |sprite| [sprite.buffer, other_page(sprite.buffer)] }
        @program.walk.select { |node| node.kind == :backing_buffer && others.key?(node.name) }.each do |patch|
          insert_beside(patch, 1, [Build.backing_buffer(others[patch.name], width: patch.width, height: patch.height,
                                                                            restored_only_after_save: patch.restored_only_after_save)])
        end
        regions = @program.walk.select { |node| %i[save_region restore_region].include?(node.kind) && others.key?(node.buffer) }
        regions.each { |region| region.parent.replace_child(region, region_of_page_drawn(region, others[region.buffer])) }
      end

      def region_of_page_drawn(region, other_buffer)
        other = region.copy
        other.set_operand(:buffer, other_buffer)
        picked = Build.if_(Build.binop(:==, Build.var_ref(PATCH_IN_USE), Build.int(0)), region.copy)
        picked.else = Build.else_(other)
        picked.default_source!(region.source)
      end

      # Is the screen tear-free from before the first wait to the end? Then every wait trades the
      # pages, and nothing has to be asked as the game runs.
      def two_pages_from_first_wait?
        return false unless @program.walk.all? { |node| node.kind != :screen || node.buffered }

        setting_up = @program.children.reject { |node| node.kind == :func }.take_while do |statement|
          statement.walk.none? { |node| %i[wait_vblank loop].include?(node.kind) || node.callees.any? }
        end
        setting_up.any? { |statement| statement.kind == :screen }
      end

      # Keep in SCREEN_PAGE_COUNT how many pages the current screen has: after each `screen` line,
      # and as a scene with no such line takes over from a screen of tiles, which puts its own kind
      # back (IR::SceneHandover).
      def track_screen_page_count
        @screen_page_count_tracked = true
        start_at_boot(SCREEN_PAGE_COUNT, IR::SceneHandover.tiles?(@default_screen_mode || :bitmap) ? 0 : 1)
        @program.walk.select { |node| node.kind == :screen }.each do |line|
          insert_beside(line, 1, screen_page_count_nodes(pages_of(line.mode, line.buffered)))
        end
        track_inherited_page_counts
      end

      def track_inherited_page_counts
        modes = IR::Modes.resolve(@program)
        routines = @program.children.select { |node| node.kind == :func }.to_h { |func| [func.name, func] }
        modes.scene_funcs.each do |name|
          routine = routines[name]
          next if routine.nil? || routine.children.any? { |node| node.kind == :screen }

          mode = modes.mode_of(name)
          pages = pages_of(IR::Modes::SCREEN_OF_MODE.fetch(mode), mode == IR::Modes::BUFFERED)
          arrival = screen_page_count_nodes(pages)
          arrival = [Build.if_(screen_page_count_is(0), *arrival)] unless pages.zero?
          arrival.reverse_each { |node| routine.insert_child(0, node) }
        end
      end

      def pages_of(screen, tear_free)
        return 0 if IR::SceneHandover.tiles?(screen)

        tear_free ? 2 : 1
      end

      # Record that the screen now has +pages+. One that becomes tear-free goes on drawing on the
      # page it has and starts the other black, with no sprite on it.
      def screen_page_count_nodes(pages)
        set_count = Build.set(SCREEN_PAGE_COUNT, Build.int(pages))
        return [set_count] unless pages == 2

        forgotten = @sprites.map { |sprite| Build.set(other_page(sprite.painting_notes.first), Build.int(0)) }
        [Build.if_(Build.binop(:!=, Build.var_ref(SCREEN_PAGE_COUNT), Build.int(2)), set_count, *forgotten)]
      end

      def screen_page_count_is(pages) = Build.binop(:==, Build.var_ref(SCREEN_PAGE_COUNT), Build.int(pages))
    end
  end
end
