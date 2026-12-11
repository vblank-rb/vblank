# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A plain number a save record keeps, handed to `keep` in setup: `files.keep hearts`,
    # `files.keep part.hearts`, `save_data(:file) { keep stats.lives }`. Setup runs as Ruby, so
    # `keep` is handed the number Ruby holds, 3, which says nothing of where it came from. So the
    # line is read: each argument handed as a plain value is read from the tree where the call is
    # written, as the place Ruby read it from, with setup's objects in hand. The place is then one the
    # game changes, since a load writes it, and the record keeps its variable, as it keeps a `var`
    # line's.
    #
    # A place is a local of setup, an instance variable of a part, or a Struct's field, read by
    # name, by an `attr_reader` or a member's reader, or by a method of one line that answers one
    # of those (`def hearts = @player.hearts`). Anything else is no place, and is refused as Ruby's
    # value is today: a number worked out from others cannot be put back by a load.
    #
    # Mixed into Walk, which reads the argument.
    module KeptPlaces
      # Where an argument of `keep` is, read before the game is built: a local's Key and the binding
      # that reaches it, or an object's field, and where it is written (+place+, for a refusal).
      Target = Data.define(:key, :binding, :object, :name, :place)

      public

      # +node+, an argument of `keep` handed as a plain value, read as the place Ruby read it from
      # (Target), or nil where it reads no place.
      def kept_place(node)
        @scopes_of_no_tree = 1
        in_scope({}) { kept_target(node) }
      end

      # How many values the `*` at +node+, an argument of `keep`, handed over, or nil where what it spreads is no
      # Array the walk knows the length of.
      def kept_splat_size(node)
        @scopes_of_no_tree = 1
        given = in_scope({}) { value(node.expression) }
        return given.items.size if given.is_a?(Walk::PlayedArray)

        given.instance_of?(Array) ? given.size : nil
      end

      private

      def kept_target(node)
        case node
        when Prism::ParenthesesNode then only_line(node.body)&.then { |line| kept_target(line) }
        when Prism::LocalVariableReadNode then kept_local(node)
        when Prism::InstanceVariableReadNode then kept_field(node, @self, node.name)
        when Prism::CallNode then kept_call(node)
        end
      end

      # The one line +node+ (a body) holds, or nil.
      def only_line(node)
        return node unless node.is_a?(Prism::StatementsNode)

        node.body.one? ? node.body.first : nil
      end

      # A local of setup: one of the walk's own has no place past the line, and a method walked for
      # its answer (#kept_in_method) has no locals.
      def kept_local(node)
        return nil if @binding.nil? || pass_local?(node.depth)

        Target.new(key: place_key(node.depth, node.name), binding: @binding, object: nil, name: node.name, place: place(node))
      end

      def kept_field(node, object, name)
        return nil if object.is_a?(Kinds::Made) || Kinds.played?(object) || object.frozen?

        Target.new(key: nil, binding: nil, object: object, name: name, place: place(node))
      end

      # A reader with no arguments, on a part setup made: an `attr_reader`, a Struct's member, or a
      # method of the game's whose one line reads a place.
      def kept_call(node)
        return nil unless node.arguments.nil? && node.block.nil? && !node.safe_navigation?

        receiver = node.receiver ? value(node.receiver) : @self
        return nil if receiver.equal?(@builder) || Methods::CORE.any? { |kind| receiver.is_a?(kind) }

        method = method_of(receiver, node.name)
        return nil if method.nil? || hidden_from?(node, receiver, method)
        return kept_field(node, receiver, member_named(method)) if member?(receiver, method)
        return kept_field(node, receiver, :"@#{method.original_name}") if attribute?(method)

        kept_in_method(node, receiver, method) if game_source?(method)
      end

      # +method+ of +receiver+, of no parameters and one line, read as the place that line reads.
      def kept_in_method(node, receiver, method)
        return nil if @calls_deep >= Methods::MOST_CALLS_DEEP

        found = Source.method_tree(method, called_at: place(node))
        definition = found.node
        return nil unless definition.is_a?(Prism::DefNode) && definition.parameters.nil? && !ensured_body?(definition)

        line = only_line(definition.body) or return nil
        Walk.new(@builder, found, nil, @places, @settings, self_object: receiver, calls_deep: @calls_deep + 1).kept_place(line)
      end

      # The builder of a game on the compiler, as setup hands `keep` a plain value. Mixed into
      # PerFrameVerbs.
      #
      # ### When the line is read
      #
      # `keep` is handed the values alone, so the line is read once Ruby is back where it was
      # called, at the next line of its file or the end of its method or block: there that frame's
      # locals and `self` are in hand (as ReadingVerbs::Setup#check_method_frame reads a method's).
      # Each value stands in its record until then (Builder::SaveRecords::KeptPlace).
      #
      # The variable of each place is made once setup has run (#claim_kept_places!), so it starts
      # from what setup left in the place, as every place the game changes does. Made then, it is
      # noted written, which tells the next build to read it as the game's from its first line, in
      # per-frame code walked before setup ended (RubyCompiler.next_build).
      module Setup
        # The file of the walk, which is on Ruby's stack where per-frame code calls a verb.
        WALK_FILE = File.join(__dir__, "walk.rb").freeze

        private

        # Whether the places of +kept+, each a Builder::SaveRecords::KeptPlace handed to `keep`, will be read: where
        # `keep` was called in setup, a TracePoint is set to read them when Ruby comes back to the caller. A value per-frame
        # code handed over is no place of setup's, so the answer there is false.
        def read_kept_places(kept)
          locations = caller_locations
          # A call a walk makes is per-frame code's, which hands over the number as it is.
          return false if !@ruby_compiler_in_setup || locations.any? { |each| each.path == WALK_FILE }

          library = VBlank::LIBRARY_FOLDER
          location = locations.find { |each| !each.path.start_with?(library) } or return false
          read_kept_places_on_return(kept, location)
          true
        end

        # Reads the places of +kept+ from the call of `keep` at +location+, once Ruby is back in the frame that called it:
        # the first event of a line, or of the end, of the method or block the call is written in. A method of the same file
        # that the line calls after `keep` runs first, and its lines are outside that method or block.
        def read_kept_places_on_return(kept, location)
          place = ReadingVerbs.place_of(location)
          sites = ReadingVerbs.calls_at(location, :keep)
          # A `keep` the line does not show (`send(:keep, ...)`) reads no place.
          return (@ruby_compiler_kept_places ||= []).concat(kept.map { |one| [one, nil] }) if sites.empty?
          raise Refused.at(place, "Two calls of `keep` on one line", why: "The compiler cannot tell the two apart.", fix: "To fix this, write each call on a line of its own.") unless sites.one?

          site = sites.first
          trace = nil
          trace = TracePoint.new(:line, :return, :b_return) do |point|
            next unless point.path == location.path && caller_frame_event?(point, site.scopes.first)

            trace.disable
            (@ruby_compiler_kept_places ||= []).concat(kept.zip(kept_targets(kept, site, location, point.binding)))
          end
          (@ruby_compiler_kept_traces ||= []) << trace
          trace.enable(target_thread: Thread.current)
        end

        # Is +point+ an event of +scope+, the method or block a call is written in: a line inside it, or its end?
        def caller_frame_event?(point, scope)
          return false unless point.lineno.between?(scope.location.start_line, scope.location.end_line)

          case point.event
          when :return then scope.is_a?(Prism::DefNode)
          when :b_return then scope.is_a?(Prism::BlockNode) || scope.is_a?(Prism::LambdaNode)
          else true
          end
        end

        # The Target of each of +kept+, handed to the call of `keep` at +site+, at +location+, whose frame +binding+ is.
        def kept_targets(kept, site, location, binding)
          place = ReadingVerbs.place_of(location)
          @ruby_compiler_places.note_root(@ruby_compiler_setup_binding)
          walk = setup_walk(site, location.path, binding)
          spread = spread_arguments(site.call, kept.first.count, walk)
          kept.map { |one| walk.kept_place(kept_node(spread, one, place)) }
        end

        # The arguments of +call+, which handed over +count+ values, each where its value is among them: a `*` once
        # for each value it handed over, its length the rest where it is the only one, and otherwise what the walk
        # finds it spreads (nil where it finds no length, which places no value after it).
        def spread_arguments(call, count, walk)
          written = (call.arguments&.arguments || []).reject { |node| node.is_a?(Prism::KeywordHashNode) || node.is_a?(Prism::BlockArgumentNode) }
          splats = written.count { |node| node.is_a?(Prism::SplatNode) }
          spread = []
          written.each do |node|
            next spread << node unless node.is_a?(Prism::SplatNode)

            size = splats == 1 ? count - written.size + 1 : walk.kept_splat_size(node)
            return spread + [node] unless size

            spread.concat([node] * size)
          end
          spread
        end

        # The argument of +spread+ (#spread_arguments) that handed +kept+ over. A value a `*` handed over is in no place
        # the line shows.
        def kept_node(spread, kept, place)
          node = spread[kept.at]
          return node unless node.nil? || node.is_a?(Prism::SplatNode)

          raise Refused.at(place, "`keep` given a number by `*`", why: "The compiler reads each number where it is written, to find the place it is in.",
                                                                 fix: "To fix this, write each number out.")
        end

        # Each value `keep` was handed in setup put in its record as the variable of its place, now that setup has run.
        def claim_kept_places!
          (@ruby_compiler_kept_places || []).each do |kept, target|
            if kept.value.is_a?(Array)
              next saves.claim_kept_array_later do
                saves.replace_kept_place(kept, kept_array_lists(kept.value, target))
              end
            end

            variable = target && @ruby_compiler_places.kept_variable(target)
            saves.replace_kept_place(kept, kept_handle(variable))
          end
          @ruby_compiler_kept_places = nil
        end

        # The list +array+, handed to `keep`, is on the console: the room it has there is made now, as it is when per-frame
        # code first reads it, so a record can keep its list. A load writes the Array, so the next build reads it as the
        # game's from its first line. An Array of objects is kept with its room's lists. One of
        # numbers whose size the game changes, or that may hold nil, keeps more than one list, which
        # a record does not keep yet, so it is refused in plain words.
        def kept_array_lists(array, target)
          place = target&.place || "A `keep` line"
          room = @ruby_compiler_places.changed_array_room(array, place, sized: false)
          lists = room.instance_of?(ObjectArrayRoom) ? room.kept_lists : room.kept_list&.then { |list| [list] }
          unless lists
            raise Refused.not_built_yet(place, "An Array kept in a save record that may hold nil, or changes its size,")
          end

          lists
        end

        # The handle of +variable+'s number, for a record to keep; nil where the place holds an object, or may hold nil.
        def kept_handle(variable)
          return nil unless variable.instance_of?(Kinds::Variable) && !variable.or_nil?

          variable.handle
        end
      end
    end
  end
end
