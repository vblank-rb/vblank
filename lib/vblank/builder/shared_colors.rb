# frozen_string_literal: true

module VBlank
  class Builder
    # `shares_colors_with:` on `background` and `status_bar`: a concern of Builder.
    #
    # The background with the setting is never told `draw_with`. Once the whole program is
    # declared, it is given the other background's steps, each kept only for the lists its own
    # tiles are drawn from, and its colours are written by the other's number. What reaches the
    # lowerings is an ordinary recoloured background, whose write names the background it takes
    # the number of.
    module SharedColors
      # What `shares_colors_with:` is where the game did not write it, which nil is not: a variable
      # a scene gives its background is still nil on a line outside every scene.
      NOT_GIVEN = Ractor.make_shareable(Object.new)

      # One declaration told `shares_colors_with:`: the background with the setting, the one it
      # takes the number of, and the scene the declaration is in (nil outside every scene).
      Share = Data.define(:background, :leader, :scene_gate)

      # One write of a background's colours: the background, and the leader whose write it goes
      # beside, nil for the leader's own.
      PaletteWrite = Data.define(:background, :leader)

      # One comparison between frames and the colour writes it makes: the variable the game set,
      # the one that holds what was written, the scenes it runs in, and each PaletteWrite it makes,
      # the leader's own first.
      ColorWrite = Data.define(:requested, :in_force, :gates, :writes)

      private

      # Called by `background` and `status_bar` once the declaration is made.
      def share_colors(background, given)
        return if NOT_GIVEN.equal?(given)

        refuse_share_with_nil!(background) if given.nil?
        leader = given.is_a?(DSL::StatusBar) ? given.background : given
        refuse_bad_share!(background, leader, given)
        background.share_colors_with!(leader)
        @color_shares << Share.new(background: background, leader: leader, scene_gate: @current_scene_gate)
      end

      def refuse_share_with_nil!(background)
        raise ArgumentError,
              "#{background.error_subject} has `shares_colors_with: nil`. The background that it names does " \
              "not exist yet at that line, because a scene's lines run after the lines outside it. To fix " \
              "this, declare :#{background.name} in the scene, after the background that it shares with."
      end

      def refuse_bad_share!(background, leader, given)
        subject = background.error_subject
        unless leader.is_a?(DSL::Background) && @background_handles.include?(leader) && leader.name != background.name
          raise ArgumentError,
                "#{subject} has `shares_colors_with: #{given.inspect[0, 60]}`. That is not a background of this game " \
                "that it can share with. To fix this, give it the value of another `background` or `status_bar`, " \
                "like `shares_colors_with: field`."
        end
        return unless @color_shares.any? { |share| share.background.name == leader.name || share.leader.name == background.name }

        raise ArgumentError,
              "#{subject} has `shares_colors_with:`, and a background that shares cannot also be shared with. " \
              "To fix this, give both backgrounds `shares_colors_with:` the same background that shares nothing."
      end

      # Gives each background with the setting the steps of the one it shares with. Before the
      # changing lists are linked, so a background shared with one that follows a list follows it
      # too.
      def link_shared_colors
        @color_shares.each do |share|
          name = share.background.name
          told = @background_handles.find { |handle| handle.name == name && handle.draw_with_called? }
          told&.refuse_draw_with_while_sharing!(share.leader)
          refuse_uneven_share!(share)
          share.background.follow_shared_colors!(share.leader)
        end
      end

      # A background's colours are kept by its name, and written between frames while its scene is
      # up. So the sharer takes one leader in every scene it is in, and is in every scene the
      # leader is: otherwise a scene could come up with another number than its field's.
      def refuse_uneven_share!(share)
        name = share.background.name
        leader = share.leader.name
        others = @color_shares.select { |other| other.background.name == name && other.leader.name != leader }
        unless others.empty?
          raise ArgumentError,
                "#{share.background.error_subject} shares the colors of :#{leader} in one scene and of " \
                ":#{others.first.leader.name} in another. A name keeps one set of colors for the whole game. To fix " \
                "this, give each scene's sharer a name of its own, or give the backgrounds it shares with one name."
        end
        refuse_missing_from_scenes!(share)
      end

      # The scenes that matter are those of the leader's declarations told draw_with. One never
      # told it shows its own colours, with no step for the sharer to follow.
      def refuse_missing_from_scenes!(share)
        name = share.background.name
        leader = share.leader.name
        theirs = @background_handles.select { |handle| handle.name == leader && handle.draw_with_called? }
                                    .flat_map(&:declared_gates).uniq
        ours = declared_background(name).scene_gates
        everywhere = theirs.include?(nil)
        if ours.include?(nil)
          return if everywhere || theirs.empty?
        elsif !everywhere && (theirs - ours).empty?
          return
        end

        subject = share.background.error_subject
        if ours.include?(nil)
          raise ArgumentError,
                "#{subject} shares the colors of :#{leader}. :#{name} is outside every scene and :#{leader} is " \
                "in a scene. To fix this, declare :#{name} in the scene, after :#{leader}."
        end
        raise ArgumentError,
              "#{subject} shares the colors of :#{leader}, and :#{leader} is on screen in scenes where " \
              ":#{name} is not. To fix this, declare :#{name} " \
              "#{everywhere ? 'outside every scene' : "in the same scenes as :#{leader}"}."
      end

      # The names that are written beside their leader's own colours, each to its leader's name.
      # A leader that follows several changing lists has no number: each list writes its own
      # tiles, so the sharer follows them for itself.
      def shared_color_leaders
        @color_shares.to_h { |share| [share.background.name, share.leader.name] }
                     .select { |_, leader| declared_background(leader).shown_colors }
      end

      # The colour writes between frames: one comparison for each background's own number, with
      # the writes of those that share it beside it, on the scenes it runs in.
      def color_writes
        leaders = shared_color_leaders
        backgrounds_that(&:draws_with_colors?).reject { |name, _| leaders.key?(name) }.map do |name, background|
          sharers = leaders.select { |_, leader| leader == name }.keys
          [name, ColorWrite.new(requested: background.shown_colors, in_force: background.live_colors,
                                gates: background.scene_gates,
                                writes: [PaletteWrite.new(background: name, leader: nil),
                                         *sharers.map { |sharer| PaletteWrite.new(background: sharer, leader: name) }])]
        end
      end

      # The statements of +write+'s comparison: each background's colours, and, for a sharer that
      # walks between areas, the number it now shows, which its areas read.
      def color_write_statements(write)
        write.writes.flat_map do |palette|
          name = palette.background
          colors = Build.background_colors(name, which: Build.var_ref(write.requested), beside: palette.leader)
          next colors unless palette.leader && declared_background(name).node.several_sets?

          [colors, Build.set(IR::Nodes::Background.live_colors_var(name), Build.var_ref(write.requested))]
        end
      end

      # A program with no frame boundary has no gap to move the writes to, so each write of a
      # leader's colours, where the game made it, has the sharer's right after it.
      def share_colors_at_write_sites
        shared_color_leaders.each do |name, leader|
          @background_handles.select { |handle| handle.name == leader }.flat_map(&:color_write_nodes).each do |write|
            added = Build.background_colors(name, which: write.which, beside: leader)
            write.parent.children.insert(write.parent.children.index(write) + 1, added)
            added.parent = write.parent
          end
        end
      end
    end
  end
end
