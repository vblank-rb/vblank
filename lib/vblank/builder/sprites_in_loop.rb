# frozen_string_literal: true

module VBlank
  class Builder
    # Sprites whose `sprite` line stands in the game loop, on a painted screen.
    #--
    # A concern of Builder. Such a line runs again on later passes, and the sprite it made is on the
    # picture already then. So two places paint it: the repaint at each frame boundary, as it does
    # every other painted sprite, and the line. The repaint has to, since it alone rubs a sprite out
    # before it draws it, on each of a tear-free screen's two pictures, and on passes the line does
    # not run.
    #
    # ### The rule
    #
    # - On a pass where the sprite's line runs, the sprite is whole on what the game painted before
    #   the line.
    # - On a pass where it does not run, the sprite is as one made in setup: painting covers it
    #   until the next frame.
    # - A clear of the screen takes it off until its line runs again, or a `show`. So the clear
    #   sets a flag of its own, which the line and the `show` reset, and the repaint leaves the
    #   sprite alone while it is set.
    # - So painting that is not in the line's own body never takes the sprite off or puts it back.
    #   The line does that.
    #
    # What the line does depends on where the painting stands:
    #
    # - A fill known to cover the screen, wherever it is, marks every sprite as off the picture
    #   (Sprites#finalize_sprite_clears), and the line paints it again.
    # - Painting before the line in the same body (the loop's, a `once`'s, an `if`'s): the sprite
    #   is rubbed out just before the first of it, and the line paints it again. This is exact.
    # - Painting further out: the line draws a sprite that has not moved or changed on top, without
    #   putting back what was under it, so its see-through parts show what the game has just
    #   painted. A sprite that has moved or changed is put back at its old place first.
    #
    # ### What this leaves
    #
    # What a sprite remembers as under it is from before such painting until something rubs it out
    # on a clean picture. So once a fill has run in a body outside the line's, a later frame can
    # show the old ground through the sprite, or where it moved from. A sprite made in setup does
    # the same, and painting across a sprite is the author's to avoid with `hide` and `show`.
    #
    # ### Sprites in front
    #
    # A sprite in front of one that a line paints stays whole, whether or not the two touch. One way
    # serves every line. The sprites in front are taken off before the painting in the line's own
    # body, and before the line where it saves what is under its sprite. After the line, each one
    # taken off is put back as it was last drawn, unless the game has hidden it since. So a sprite
    # that has moved or turned shows it at the next frame, as it does beside a `hide` or a `show`.
    # Where the line draws over painting further out, one still on the picture is drawn again on
    # top. A sprite whose line is on the other side of an `if` does not run on the same pass, so it
    # is left alone: the painting covers it.
    #
    # One in front that was made in the loop is not put back over painting that has covered it on
    # this pass, unless its own line has run: a coin whose line stopped goes when the field is
    # painted. Each such sprite keeps a variable that the painting sets where it meets its square,
    # and only a game that paints before the line of a sprite behind one keeps it. Painting whose
    # place the program does not say (text, a pixel, a worked-out rectangle, any rectangle in a game
    # with a camera) sets nothing, and the sprite is put back.
    #++
    module SpritesInLoop
      # What paints into the picture, but for a sprite's own painting.
      PICTURE_PAINTING = IR::Backends::PaintedPutUps::PAINTING_KINDS

      private

      # Is what is recorded now in the game loop's own body, or in a block or a test there?
      def recording_in_game_loop? = @container_stack.any? { |open| open.kind == :loop }

      def loop_sprites = @loop_sprites ||= []

      # Adds what the line of each sprite made in the loop needs, once the whole game is read. Runs
      # before the passes that write round what paints a sprite.
      def finalize_loop_sprites
        made = loop_sprites_in_program
        return if made.empty?

        finalize_name_dispatches # a call by a picked name has its funcs only after this
        painting = painting_routines
        made.each do |sprite|
          emit_made_flag(sprite)
          emit_rub_out_and_redraw(sprite, painting)
        end
      end

      def loop_sprites_in_program
        sprites_back_to_front.reverse.select { |sprite| loop_sprites.include?(sprite) && in_program?(sprite.line_node) }
      end

      # The repaint leaves a sprite alone until its line has run: the boundary before the first
      # pass, or one above the loop, comes before the line has made it. The line sets a flag, which
      # the repaint tests. In a game that clears the screen, a clear sets a second flag, which the
      # line and a `show` reset (Sprites#finalize_sprite_clears).
      def emit_made_flag(sprite)
        start_at_boot(sprite.made_variable, 0)
        ran = [Build.set(sprite.made_variable, Build.int(1))]
        sprite.gate_repaint_on_made_flag
        if whole_screen_clears.any?
          start_at_boot(sprite.cleared_variable, 0)
          ran << Build.set(sprite.cleared_variable, Build.int(0))
          sprite.gate_repaint_on_cleared_flag
        end
        insert_beside(sprite.line_node, 0, ran.each { |node| node.default_source!(sprite.source) })
      end

      # Rub the sprite out before painting in the line's own body, and have the line draw on top
      # after painting further out.
      def emit_rub_out_and_redraw(sprite, painting)
        line = sprite.line_node
        first = painters_before(line, painting).first
        insert_beside(first, 0, [sprite.rub_out_node_beside_painting]) if first && !clears_picture?(first)
        emit_forgets_where_covered(sprite, painting)
        return unless painted_further_out?(line, painting)

        keep_drawn_pose(sprite)
        sprite.draw_on_top_where_made
      end

      # A rectangle painted over the whole square of +sprite+ leaves nothing of it on the picture,
      # so mark it as off. Putting its saved square back later would paint what was under it before
      # the rectangle, an old sprite among it.
      def emit_forgets_where_covered(sprite, painting)
        statements_painting_before(sprite.line_node, painting).each do |painter|
          covered = painted_square_test(painter, sprite, whole: true)
          insert_beside(painter, 1, [sprite.forget_drawn_node(covered)]) if covered
        end
      end

      # Does painting stand before the line in a body round the line's own, up to the loop's? A wait
      # for the screen repaints every sprite, so painting above one does not count, and painting
      # that clears the screen takes the sprite off by itself.
      def painted_further_out?(line, painting)
        statement = line
        until statement.parent.kind == :loop || siblings_before(statement).any? { |each| waits_for_screen?(each) }
          statement = enclosing_statement(statement)
          return true if painters_before(statement, painting).any? { |each| !clears_picture?(each) }
        end
        false
      end

      # Keep the sprites in front whole over each line of the loop. Runs once each sprite knows
      # which of its pictures to keep (#finalize_sprite_changes).
      def finalize_loop_sprite_lifts
        order = sprites_back_to_front
        states = shown_states
        painting = painting_routines
        loop_sprites_in_program.each do |sprite|
          in_front = order.drop(order.index(sprite) + 1).select { |other| lifted_round_line?(sprite, other, states) }
          emit_lifts_round_line(sprite, in_front, painting) if in_front.any?
        end
      end

      def emit_lifts_round_line(sprite, in_front, painting)
        in_front.each { |other| keep_drawn_pose(other) }
        line = sprite.line_node
        covered = emit_cover_flags(sprite, in_front, painting)
        rub_out = sprite.line_rub_out
        if rub_out
          insert_beside(rub_out, 0, take_offs_front_to_back(sprite, in_front, covered, painting_follows: true))
        end
        # Where the line saves, one whose own line has painted it since comes off as well.
        take_offs = take_offs_front_to_back(sprite, in_front, covered, painting_follows: false)
        insert_beside(line, 0, [sprite.build_when_line_saves_node(take_offs)])
        back = in_front.map { |other| other.put_back_after_line_node(draw_again: sprite.drawn_on_top?, covered: covered[other]) }
        insert_beside(line, 1, back)
      end

      # The take offs of those in front. One made in the loop comes off where it touches
      # +sprite+, whose rub-out and save would else mix with it, covered or not: the variable
      # decides only whether it is put back. Away from there, a covered one stays as painted.
      # Before painting in the line's own body, there only one whose line has run comes off.
      def take_offs_front_to_back(sprite, in_front, covered, painting_follows:)
        in_front.reverse.map do |other|
          if covered[other]
            near = squares_meet_test(other, sprite, sprite.drawn_at)
            near = Build.binop(:or, near, squares_meet_test(other, sprite, sprite.placed_at)) unless painting_follows
          end
          other.take_off_for_line_node(covered: covered[other], near: near, painting_follows: painting_follows)
        end
      end

      # The test that the square +one+ was last drawn in meets the square of +other+ whose corner is
      # +corner+.
      def squares_meet_test(one, other, corner)
        left, top = one.drawn_at
        x, y = corner
        width, height = sprite_square(one)
        across, down = sprite_square(other)
        meets_test([left, width], [x, across], [top, height], [y, down])
      end

      # The test that two spans meet across and two down, each a place and a length in pixels.
      def meets_test(*spans)
        spans.each_slice(2).flat_map do |(a, a_length), (b, b_length)|
          [Build.binop(:<, a, Build.binop(:+, b, Build.int(b_length))),
           Build.binop(:<, b, Build.binop(:+, a, Build.int(a_length)))]
        end.reduce { |all, test| Build.binop(:and, all, test) }
      end

      # Where the game paints before the line of +sprite+, one in front that was made in the loop
      # is not put back over painting that has covered it since the pass began, unless its own
      # line has run: the painting covers it, as it covers one made in setup whose line stopped.
      # That is painting whose place the program says, a rectangle of written numbers in a game with
      # no camera.
      # This gives each of those the variable that says so, and has the painting set it.
      def emit_cover_flags(sprite, in_front, painting)
        covered = {}.compare_by_identity
        return covered unless sprite.line_rub_out || sprite.drawn_on_top?

        painters = statements_painting_before(sprite.line_node, painting)
        in_front.select(&:line_node).each do |other|
          covered[other] = emit_cover_flag(other)
          painters.each { |painter| emit_cover_mark(painter, other) }
        end
        covered
      end

      # A variable that is 0 at the start of each pass, 1 once painting has covered +sprite+ and 2
      # once its line runs.
      def emit_cover_flag(sprite)
        (@cover_flags ||= {}.compare_by_identity)[sprite] ||= sprite.cover_variable.tap do |flag|
          start_at_boot(flag, 0)
          body = sprite.line_node
          body = body.parent until body.parent.kind == :loop
          insert_beside(body.parent.children.first, 0, [Build.set(flag, Build.int(0)).default_source!(sprite.source)])
          insert_beside(sprite.line_node, 0, [Build.set(flag, Build.int(2)).default_source!(sprite.source)])
        end
      end

      # Have +painter+ set the variable of +sprite+ where it paints over its square.
      def emit_cover_mark(painter, sprite)
        marked = (@cover_marks ||= {}.compare_by_identity)[painter] ||= Set.new
        return unless marked.add?(sprite.cover_variable)

        flag = sprite.cover_variable
        unmarked = Build.binop(:==, Build.var_ref(flag), Build.int(0))
        overlap = painted_square_test(painter, sprite)
        return unless overlap

        mark = Build.if_(Build.binop(:and, unmarked, overlap), Build.set(flag, Build.int(1))).default_source!(sprite.source)
        insert_beside(painter, 1, [mark])
      end

      # The test that the rectangle +painter+ fills meets the square `sprite` is drawn in, or with
      # +whole+ covers it. Nil where the program does not say what it fills, and in a game with a
      # camera, which moves it. Such painting is not marked, so the sprite is put back over it: a
      # score painted in a corner must not take it off the picture.
      def painted_square_test(painter, sprite, whole: false)
        return if !IR::WholeScreen::RECT_FILLS.include?(painter.kind) || camera_moves_painting?

        x, y, w, h = [painter.x, painter.y, painter.w, painter.h].map { |operand| IR::KeptWidths.written_number(operand) }
        return if [x, y, w, h].include?(nil)

        left, top = sprite.drawn_at
        width, height = sprite_square(sprite)
        spans = [[Build.int(x), w], [left, width], [Build.int(y), h], [top, height]]
        whole ? covers_test(*spans) : meets_test(*spans)
      end

      # The test that each first span holds the second, across and then down.
      def covers_test(*spans)
        spans.each_slice(2).flat_map do |(a, a_length), (b, b_length)|
          [Build.binop(:<=, a, b),
           Build.binop(:<=, Build.binop(:+, b, Build.int(b_length)), Build.binop(:+, a, Build.int(a_length)))]
        end.reduce { |all, test| Build.binop(:and, all, test) }
      end

      def camera_moves_painting? = @program.walk.any? { |node| node.kind == :camera }

      def sprite_square(sprite)
        buffer = @program.walk.find { |node| node.kind == :backing_buffer && node.name == sprite.buffer }
        [buffer.width, buffer.height]
      end

      # The statements that paint, in what stands before +line+ in its own body and those round it.
      def statements_painting_before(line, painting)
        painters = painters_before(line, painting)
        statement = line
        until statement.parent.kind == :loop
          statement = enclosing_statement(statement)
          painters += painters_before(statement, painting)
        end
        statements_painting_under(painters, painting)
      end

      # The statements under +nodes+ that paint, with those of each routine they call: a rectangle
      # in a `func` has its place written there.
      def statements_painting_under(nodes, painting, entered = Set.new)
        nodes.flat_map { |node| IR::Reach.statements_under(node).to_a }.flat_map do |each|
          names = each.callees.select { |name| painting.include?(name) && entered.add?(name) }
          funcs = @program.children.select { |node| node.kind == :func && names.include?(node.name) }
          [*(each if paints_itself?(each)), *statements_painting_under(funcs, painting, entered)]
        end
      end

      def lifted_round_line?(sprite, other, states)
        return false unless states[other.shown_variable].include?(1) && up_together?(sprite, other)
        return true if other.line_node.nil?
        return false if other_side_of_test?(sprite.line_node, other.line_node)

        sprite.drawn_on_top? || !later_line_in_same_pass?(sprite, other)
      end

      # Are +line+ and +other+ on the two sides of one `if`, so that no pass runs both? A `repeat`
      # round the test runs both.
      def other_side_of_test?(line, other)
        sides = sides_of_tests(line)
        sides_of_tests(other).any? { |test, side| sides.key?(test) && sides[test] != side }
      end

      # Each `if` round +node+, with whether +node+ is in its `else`.
      def sides_of_tests(node)
        sides = {}.compare_by_identity
        while (body = node.parent)
          if body.kind == :repeat
            sides.clear
          elsif body.kind == :else
            sides[body.parent] = true
            body = body.parent
          elsif body.kind == :if
            sides[body] = false
          end
          node = body
        end
        sides
      end

      # The statement whose body +node+ stands in. An `else` is not a statement of any body: it is
      # part of its `if`, so the `if` is the answer for a line in either.
      def enclosing_statement(node)
        body = node.parent
        body = body.parent while body.parent.children.none? { |each| each.equal?(body) }
        body
      end

      # Is +other+, in front of +sprite+, never on the picture as the line of +sprite+ paints it? So
      # it is where its own line comes later in the same body, with no wait for the screen and no
      # clear between: a pass that makes, clears away or rubs out the one does so to both, and no
      # `show` paints +other+ in between. Such a pair needs no take off.
      def later_line_in_same_pass?(sprite, other)
        line, later = sprite.line_node, other.line_node
        return false if later.nil? || other.change_regions.any?

        between = line.parent.children.drop_while { |each| !each.equal?(line) }
        at = between.index { |each| each.equal?(later) }
        !at.nil? && between.take(at).none? { |each| waits_for_screen?(each) || can_clear_screen?(each) }
      end

      # Can +node+, or a routine it calls, clear the whole screen?
      def can_clear_screen?(node)
        @clearing_routines ||= routines_reaching { |each| clears_picture?(each) }
        IR::Reach.statements_under(node).any? do |each|
          clears_picture?(each) || each.callees.any? { |name| @clearing_routines.include?(name) }
        end
      end

      # The statements before +node+ in its own body.
      def siblings_before(node) = node.parent.children.take_while { |each| !each.equal?(node) }

      # Those of them, from the last that waits for the screen, that paint into the picture.
      def painters_before(node, painting)
        since_wait = siblings_before(node).reverse.take_while { |each| !waits_for_screen?(each) }.reverse
        since_wait.select { |each| paints_picture?(each, painting) }
      end

      def waits_for_screen?(node) = node.walk.any? { |each| each.kind == :wait_vblank }

      def clears_picture?(node) = IR::WholeScreen.covers_screen?(node, @program.described_console.screen_size)

      # Can +node+, or a routine it calls, paint into the picture?
      def paints_picture?(node, painting)
        IR::Reach.statements_under(node).any? { |each| paints_itself?(each) || each.callees.any? { |name| painting.include?(name) } }
      end

      def paints_itself?(node)
        PICTURE_PAINTING.include?(node.kind) && !(node.respond_to?(:written_as) && node.written_as == :sprite)
      end

      # The names of the routines that paint into the picture, or call one that does.
      def painting_routines = routines_reaching { |node| paints_itself?(node) }

      # The names of the routines that hold a statement the block picks, or call one that does.
      def routines_reaching(&picks)
        funcs = @program.children.select { |node| node.kind == :func }
        reaching = funcs.select { |func| func.walk.any?(&picks) }.to_set(&:name)
        loop do
          more = funcs.reject { |func| reaching.include?(func.name) }
                      .select { |func| func.walk.any? { |node| node.callees.any? { |name| reaching.include?(name) } } }
          return reaching if more.empty?

          reaching.merge(more.map(&:name))
        end
      end
    end
  end
end
