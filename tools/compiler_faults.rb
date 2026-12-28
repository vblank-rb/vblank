#!/usr/bin/env ruby
# frozen_string_literal: true

# Faults put in the plain Ruby compiler on purpose, one at a time, to see that its tests catch each:
#
#   ruby tools/compiler_faults.rb          every fault
#   ruby tools/compiler_faults.rb nil row  those whose words hold "nil" or "row"
#
# Each is a mistake that was made once while the compiler was written, or one like it. It is put in a copy of
# the library (never in this checkout), and the test files expected to catch it are run there. A fault that
# no test catches is printed, and the tool fails.

require "bundler/setup"
require "etc"
require "fileutils"
require "tmpdir"

module CompilerFaults
  COMPILER = "lib/vblank/ruby_compiler"
  TESTS = "test/all/vblank/ruby_compiler"
  COSTS = "test/lowering/gba/vblank/ruby_compiler"
  # The tests of what one console alone can do: a name ending `_on_the_advance`.
  ADVANCE = "test/console/gba/vblank/ruby_compiler"

  # How long the tests of one fault may take, in seconds: a fault can make a loop that never ends.
  LIMIT = 60

  # One fault: what is wrong, +from+ in +file+ (once, and no more) made +to+, and the +tests+ that catch it.
  Fault = Data.define(:words, :file, :from, :to, :tests) do
    def path = "#{COMPILER}/#{file}.rb"
    def test_files = tests.map { |each| "#{folder_of(each)}/test_#{File.basename(each)}.rb" }

    # A test named with a folder (`builder/save_data_plain_numbers`) is in that folder of test/all/vblank.
    def folder_of(test)
      return "test/all/vblank/#{File.dirname(test)}" if test.include?("/")
      return COSTS if test.end_with?("_cost")
      return ADVANCE if test.end_with?("_on_the_advance")

      TESTS
    end
  end

  def self.fault(words, file, from, to, *tests) = Fault.new(words: words, file: file, from: from, to: to, tests: tests)

  FAULTS = [
    # A value of the compiler's own given to the game.
    fault("the side of an `&&` where a number is never false holds a sign for true", "nil_operators",
          "known.equal?(ALWAYS_TRUE) ? nil : known", "known", "nil_operators"),
    # A place that holds nil, a number and another kind.
    fault("a number that may be nil loses nil beside another kind", "mixed_kinds",
          "return build.binop(:+, absent, build.int(NUMBER)) if kind == :number", "return build.int(NUMBER) if kind == :number", "flag_then_number"),
    fault("a flag that may be nil loses nil beside another kind", "mixed_kinds",
          "tag = build.binop(:&, held.copy, build.int(OrNil::NIL_FLAG))", "tag = build.int(FLAG)", "flag_then_number"),
    fault("false is dropped beside a number that may be nil", "kinds",
          "value = Mixed.of_or_nil(builder, value) if Mixed.beside_nil?(value) && site && mixes_at?(builder, site)", "nil",
          "dsl/plain_ruby_answers"),
    fault("a class asked of a place that mixes kinds is asked of the compiler's own object", "branches",
          "when Kinds::Mixed then return value.class_test(kind)\n", "when nil then return\n", "flag_then_number"),
    fault("a place that setup leaves nil starts as a number", "kinds",
          "become_mixed!(place, start: start_nil ? Mixed::NIL : nil)", "become_mixed!(place)", "flag_then_number"),
    fault("a place read above the line that gives it nil is not asked for nil", "kinds",
          "become_mixed_nil!(place) if @builder.mixed_nil?(@site)", "nil", "flag_then_number"),
    fault("an Array made in play keeps no byte beside the items it starts with", "made_arrays",
          "declare_tag if mixed?", "nil", "flag_then_number"),
    fault("an Array made in play reads its items at the scale its list was first made at", "array_room",
          "made_at_other_scale? ? DSL::Value.new(@builder, number.tap(&:discard!).node, fraction_bits: kept_fraction_bits) : number", "number",
          "flag_then_number"),
    fault("a read past the end leaves its number as an earlier line set it", "array_calls",
          "return number_or_nil(node, room, given, past_end: past_end) if number_or_nil?(node, room, given)", "nil", "nil_answers"),
    fault("a read past the end that gives nil is not told from a number", "array_calls",
          "past_end ? @builder.record_past_end_nil(absent) : absent.write_value(1)\n        at.write_value(0)", "at.write_value(0)", "nil_answers"),
    fault("a read past the end of an Array that mixes kinds is read as plain numbers", "array_calls",
          "return mixed_item_or_nil(room, inside, at) if room.mixed? && room.lists_kinds?", "nil", "flag_then_number"),
    fault("a parameter found to mix kinds keeps no byte from its start", "methods",
          " || Kinds::Variable.mixes_at?(@builder, site)", "", "flag_then_number"),
    fault("a block's parameter found to mix kinds is left as the Array's item", "walk",
          " || Kinds::Variable.mixes_at?(@builder, site)", "", "flag_then_number"),
    fault("a place that mixes kinds is never nil to `== nil`", "nil_calls",
          "when Kinds::Mixed then given.nilable? ? given.nil_test : false", "when Kinds::Mixed then false", "flag_then_number"),
    fault("a place that mixes kinds is never nil to `&.`", "nil_calls",
          " || (mixed?(given) && given.nilable?)", "", "flag_then_number"),
    fault("two values that are both nil differ where each keeps its nil in its own way", "nil_calls",
          "return present_compare_or_both_nil(node, receiver, name, other) if may_be_nil?(other)", "nil", "flag_then_number"),
    fault("a `when` that may be nil never matches a nil kept in another way", "nil_calls",
          "return present_compare_or_both_nil(condition, subject, :==, given) if may_be_nil?(given)", "nil", "flag_then_number"),
    fault("a Symbol the game works out is never the one that a place that mixes kinds holds", "mixed_calls",
          "(receiver.is_a?(Symbol) || receiver.is_a?(Kinds::State)) && mixed?(other)", "receiver.is_a?(Symbol) && mixed?(other)",
          "flag_then_number"),
    fault("a Range asked of a place that mixes kinds compares its nil", "branches",
          "return mixed_range_test(condition, subject, given) if mixed?(subject) && (given.is_a?(Range) || given.is_a?(Walk::PlayedRange))", "nil",
          "flag_then_number"),
    # A fact that outlives what made it true.
    fault("the line that counts the passes goes with a walk taken back", "per_frame_verbs",
          "@ruby_compiler_pass_lines[mark.container.children[index_of_mark(mark.container.children, mark) + 1]] = true", "nil",
          "walks_taken_back"),
    fault("a walk taken back for a color mix keeps the lines it recorded", "loops",
          "@builder.undo_to(mark)\n        @scopes.each_with_index { |scope, at| scope.replace(saved[at]) }\n        e\n",
          "@scopes.each_with_index { |scope, at| scope.replace(saved[at]) }\n        e\n", "color_of_known_numbers"),
    fault("a walk taken back for a color mix leaves the locals it set", "loops",
          "scope.replace(saved[at]) }\n        e\n", "scope }\n        e\n", "color_of_known_numbers"),
    fault("a mix of the number of a walk around is refused by the walk inside", "loops",
          "        raise again if @builder.catches_write_out_signals?\n", "", "color_of_known_numbers"),
    fault("a value read before a loop's round changes it is taken as it was", "order",
          "return true if @loops.any? { |frame| frame.played && taken.loops.none? { |each| each.equal?(frame) } }", "", "order"),
    fault("a value is read where it is used, and not where Ruby read it", "order",
          "return given.value if @builder.shortcuts.proved?(:copies_left_out) { !written_since?(given) }", "return given.value", "order"),
    fault("not nil is still known after the place tested is written", "nil_calls",
          "held: known.held.reject { |asked| written_since?(asked) }", "held: known.held", "nil_places"),
    fault("not nil is still known after the lines that proved it are taken back", "per_frame_verbs",
          "@pending_conditions.replace(mark.conditions)\n        forget_present_since(mark)", "@pending_conditions.replace(mark.conditions)", "nil_places"),
    fault("two kinds of the build's own variables are known by one name", "bounded_names",
          "maker.path, maker.lineno,", "maker.path,", "rounds_of_bounds"),
    fault("variables a line makes for two things are known by one name", "bounded_names",
          "maker.lineno, @ruby_compiler_making_for]", "maker.lineno]", "rounds_of_bounds"),
    fault("a method's parameters are one thing to the bounds", "methods",
          "@builder.making_variables_for(name) {", "@builder.making_variables_for(:parameter) {", "rounds_of_bounds"),
    fault("a pass's locals are one thing to the bounds", "kinds",
          "builder.making_variables_for(name) { made_at(", "builder.making_variables_for(:local) { made_at(", "rounds_of_bounds"),
    fault("a block's names are one thing to the bounds", "walk",
          "@builder.making_variables_for(each_name) do", "@builder.making_variables_for(:name) do", "rounds_of_bounds"),
    fault("a loop's rounds are one thing to the bounds", "loops",
          "@builder.making_variables_for(rounds += 1) {", "@builder.making_variables_for(rounds) {", "rounds_of_bounds"),
    fault("a bound a thrown-away round learnt too low is given up", "bounded_names",
          "if now && learnt.size == 1", "if false", "rounds_of_bounds"),
    fault("a Hash read refuses a key that may be nil", "nil_calls",
          "if keywords.empty? && reads_by_key?(receiver, name, arguments)", "if false", "known_hashes"),
    fault("a module's own method is not handed nil", "nil_calls",
          "|| receiver.is_a?(Module) ||", "||", "known_hashes"),
    fault("a fetch with no fallback refuses a key that may be nil", "known_hashes",
          "when :fetch then arguments.size == 1 ||", "when :fetch then", "known_hashes"),
    fault("a key that may be nil is looked up as a number", "known_hashes",
          "unless or_nil?(key) && !slots.keys.empty?", "unless false", "known_hashes"),
    fault("a looser bound learnt of a slot hides that it is one of the Hash's keys", "known_hashes",
          "return yield if below && below <= count", "return yield if below", "rounds_of_bounds"),
    fault("a bound of one variable is taken for another of its name", "bounded_names",
          "found.max if found.all?", "found.compact.max", "array_reads_at_bounded_variables"),
    fault("a bound of a name is asked of the last variable made by it alone", "bounded_names",
          "written.empty? ? names.last(1) : written", "names.last(1)", "array_reads_at_bounded_variables"),
    fault("a variable lent to a call in a walk taken back is not lent again", "per_frame_verbs",
          "        @ruby_compiler_free_locals = mark.free_locals.transform_values(&:dup)\n", "", "walks_taken_back"),
    fault("a variable lent in a walk taken back is held twice by the call", "per_frame_verbs",
          "        @ruby_compiler_call_locals.zip(mark.call_locals) { |held, count| held.slice!(count..) }\n", "", "walks_taken_back"),
    fault("a walk taken back leaves the starts of the variables it declared", "per_frame_verbs",
          "        (@ruby_compiler_starts_taken_back ||= []).concat(@boot_inits.drop(mark.starts))\n", "", "walks_taken_back"),
    fault("a start that a walk taken back declared goes though the game names the variable", "per_frame_verbs",
          "          when Symbol then names.delete(each)\n", "          when Symbol then nil\n", "walks_taken_back"),
    fault("a local is taken for every local its variable held before", "per_frame_verbs",
          "        @nil_answers.note_variable_lent(handle.name)\n", "", "dsl/plain_ruby_answers"),
    fault("a freed variable holds any later call's local", "per_frame_verbs",
          "like.fraction_bits : nil, place, (place.offset if place.is_a?(Source::Place))]", "like.fraction_bits : nil]", "array_reads_at_bounded_variables"),
    fault("the right side of a test is walked on after the line that decides it", "per_frame_verbs",
          "        raise @ruby_compiler_only_copies.stop if @ruby_compiler_only_copies && decides_walk?(node)\n\n", "", "walks_taken_back"),
    fault("a walk is left part way through lines that belong at power-on", "per_frame_verbs",
          "answer = recording_for_elsewhere { yield }", "answer = yield", "walks_taken_back"),
    fault("an `if` keeps the answer of a test that is a branch", "branches",
          "def leave_test_of_branch = @in_test_of_branch && raise(JoinedByBranch, self)", "def leave_test_of_branch = nil", "joined_tests_as_branches", "walks_taken_back"),
    fault("every build of a game is finished whole", "per_frame_verbs",
          "def built_again? = @ruby_compiler_places.found_new?", "def built_again? = false", "builds_done_again"),
    fault("the build that is kept is not finished", "per_frame_verbs",
          "def built_again? = @ruby_compiler_places.found_new?", "def built_again? = true", "builds_done_again"),
    fault("what one side of a branch proves is known after both", "branches",
          "met_goes_on ? present_met.select { |given_value| known_here?(given_value) } : present_since(noted)", "present_since(noted)", "nil_operators"),
    fault("the opposite of a test proves what the test does", "nil_calls",
          "tested(!test, held: known.failed, failed: known.held)", "tested(!test, held: known.held, failed: known.failed)", "nil_places"),
    fault("which of several objects a place holds is still known after it is written", "choice_calls",
          "same_place?(each.value, given) && @builder.shortcuts.proved?(:class_narrowing) { !written_since?(each) }", "same_place?(each.value, given)", "choices"),
    fault("a local that some paths do not set is not nil there", "nil_calls",
          "variable.write(nil, place(node))\n          @nil_set_at", "@nil_set_at", "nil_places"),
    fault("locals keep what rounds taken back gave them", "loops",
          "        @builder.undo_to(mark)\n        @scopes.each_with_index { |scope, at| scope.replace(saved[at]) }\n        played.call",
          "        @builder.undo_to(mark)\n        played.call", "tests_and_loops"),
    fault("a core method asks a part that the game changes", "walk", "refuse_own_answer!(node, name, asked) if @places.played_in(reached)", "", "known_core_methods"),
    fault("a core method's argument answers for itself unseen", "walk", "return pure_call(node, receiver, name, arguments, keywords) if asked.empty?", "return pure_call(node, receiver, name, arguments, keywords)", "known_core_methods"),
    fault("a part changes another as a core method asks it", "walk", "return answer unless @places.changed_part(reached)", "return answer", "known_core_methods"),
    fault("a var line's number is assigned by one name and read by another", "var_copies", "other ||= other_place.call(variable, key)", "", "var_copies"),
    fault("a field a constant's part keeps a var line's number in is unseen", "methods", "@builder.var_copies.note_used(start, [object.__id__, name], name.to_s)", "", "var_copies"),
    fault("a subclass's number has no name of its parent's", "places", "if owner != chooser ||", "if owner != object.class ||", "chosen_names"),
    fault("an item that is a var line's number is another name unseen", "array_calls", ".tap { |item| note_item_used(item, receiver) } unless", " unless", "var_copies"),
    fault("a var's number taken out of a Hash is another name unseen", "walk", "known_hash_call(node, receiver, name, arguments, keywords).tap { |item| note_item_used(item, receiver) }", "known_hash_call(node, receiver, name, arguments, keywords)", "var_copies"),
    fault("a var's number a Hash's walk hands on is another name unseen", "known_hashes", "          note_item_used(held, hash)\n", "", "var_copies"),
    fault("a name a class gives its number is not used", "places", "label = chosen_name(object, name) || chosen_entry_label(object, name) ||", "label = chosen_entry_label(object, name) ||", "chosen_names"),
    fault("a number marked unsaved is asked for by a save", "places", "@builder.note_unsaved_variable(handle.name) if", "nil if", "chosen_names"),
    fault("a block a verb is handed runs as setup unseen", "../ruby_compiler", "return if block.nil? || !compiling?(builder)", "return if true || !compiling?(builder)", "block_takers"),
    fault("a verb on no list takes a block", "block_takers", "(taking | NOT_BUILT) - SETUP - GAME_CODE - LIBRARYS_OWN", "[]", "block_takers"),
    fault("a verb that only yields takes a block", "block_takers", "(taking | NOT_BUILT)", "taking.uniq", "block_takers"),
    fault("in_scene in game code is taken for a walk of its block", "loops", "refuse_in_scene!(node) if", "nil if", "scene_setup"),
    fault("a scene nothing picks has a part that is never seen", "../builder/scenes", "        refuse_unpicked_scene_setups!\n", "", "scene_setup"),
    fault("an unpacking routine runs as plain Ruby", "../builder/data_packs", "return maker.walk_unpacking_routine(routine.block, given) if RubyCompiler.compiling?(maker)", "nil if false", "unpacking_routines"),
    fault("a stop_when's statements run once before the loop", "walk", "key == :stop_when ? loop_test(element.value) :", "false ? loop_test(element.value) :", "unpacking_routines"),
    fault("a stop_when's own writes run again each round", "walk", ".select { |statement| test_statement_to_repeat?(statement, made) }", ".select { true }", "tests_and_loops"),
    fault("a test is handed to an unpacking handle as Ruby's true", "walk", "UnpackingHandles.refuse_unread_arguments!(place(node), name, arguments, keywords) if UnpackingHandles.handle?(receiver)", "nil", "unpacking_handles"),
    fault("a port's format routine runs as plain Ruby", "../original/copy_reader", "return @builder.walk_format_routine(format, @kit) if RubyCompiler.compiling?(@builder) && walked", "nil", "unpacking_routines"),
    fault("a local a method's block writes is known as before the call", "own_blocks", "        promote_written!(node, block.node)\n", "", "own_blocks"),
    fault("a method's block runs as the method's self", "own_blocks", "self_object: @self, calls_deep: from.calls_deep", "self_object: @builder, calls_deep: from.calls_deep", "own_blocks"),
    fault("a method's block is kept past the call", "own_blocks", "return if @block_reads.key?(node) || HandedBlocks.handed_read?(node)", "return", "own_blocks"),
    fault("a block in a method's block yields to the wrong block", "own_blocks", "@scope_depths.first(made_in), @own_block,", "@scope_depths.first(made_in), from.own_block,", "own_blocks"),
    fault("an Array of the pass is read in a method's block", "own_blocks", "@scopes.size - 1 - depth >= @outer_scopes || readable_in_block?(held)", "@scopes.size - 1 - depth >= @outer_scopes || true", "own_blocks"),
    fault("an object of the pass is written in a method's block", "own_blocks", "next unless pass_local?(depth) && !plain_local?(pass_scope(depth)[name].value)", "next", "own_blocks"),
    fault("a local only a method's block sets is set whether it ran", "own_blocks", "if slot.nil? || slot.value.is_a?(Branches::Unset)\n        end", "if false\n        end", "own_blocks"),
    fault("the answer of a method's block that next gives is lost", "own_blocks", "        @next_answers = true\n", "", "own_blocks"),
    fault("block_given? is true with no block", "own_blocks", "        !@own_block.nil?", "        true", "own_blocks"),
    fault("a Hash whose default is a block is read while building", "known_hashes", "hash.default_proc.nil? && ", "", "known_hashes"),
    fault("a key with an eql? of its own is looked up while building", "known_hashes", "return true if VALUE_KEYS.any? { |kind| key.instance_of?(kind) }", "return true", "known_hashes"),
    fault("a Hash hands its walk the values for its keys", "known_hashes", "each_key: :key, each_value: :value", "each_key: :value, each_value: :key", "known_hashes"),
    fault("a var's number a Hash holds is read from a table at a key the game works out", "known_hashes", "slots.items.none? { |item| played?(item) } && ", "", "known_hashes"),
    fault("a Hash of String keys is read at a key the game works out", "known_hashes", "def looked_up_key?(key) = ", "def looked_up_key?(key) = true || ", "known_hashes"),
    fault("a fraction is a key looked up", "known_hashes", "WORKED_OUT_KEYS = %i[number state flag]", "WORKED_OUT_KEYS = %i[number state flag fraction]", "known_hashes"),
    fault("keys in a run are counted from nought", "known_hashes", "at.write_value(keys.first.zero? ? key : key - keys.first)", "at.write_value(key)", "known_hashes"),
    fault("a key past a run is a key's slot", "known_hashes", "        at.write_value(keys.size)\n        @builder.close_branch\n        at\n      end\n\n      # The slot of a flag", "        @builder.close_branch\n        at\n      end\n\n      # The slot of a flag", "known_hashes"),
    fault("a flag key false is looked up as true", "known_hashes", "at.write_value(keys.index(false) || keys.size)", "at.write_value(keys.index(true) || keys.size)", "known_hashes"),
    fault("a key found by a search of a table gives the fallback", "known_hashes", "{ known_array_call(node, slots.items, :[], [each], {}) } }, place(node))", "{ otherwise } }, place(node))", "known_hashes"),
    fault("a key that is not there is nil by fetch", "known_hashes", "absent ||= lambda do\n          missing.empty? ? @builder.stop_here!(\"\#{place(node)}: key not found: \#{key.inspect} (KeyError)\") : missing.first", "absent ||= lambda do\n          missing.first", "known_hashes"),
    fault("a sprite's y= moves it across", "walk", "(name == :x= ? sprite.x : sprite.y).write_value(kept)", "sprite.x.write_value(kept)", "sprite_places"),
    # Nil beside a value.
    fault("a number given to a place that held nil leaves it nil", "kinds", "          store(value, place)\n          @absent&.write_value(0)", "          store(value, place)", "nil_places"),
    fault("+= on a place its right side set to nil leaves it nil", "nil_calls",
          "= !variable.or_nil? || known_present?(variable.read)", "= variable || true", "nil_places"),
    fault("a break out of a walk gives what was walked", "loops",
          "keep_nil_left(node, frame.answer) if frame.answer.otherwise", "", "nil_places"),
    fault("a read past the end used on a later line is not tried as nil", "../ruby_compiler",
          "return to_try.empty? ? next_block_trying_shared_nils(block, builder) : block.trying_nil_answers(to_try)", "return nil", "nil_answers"),
    fault("a game refused for a nil it was tried with is refused for good", "../ruby_compiler",
          "        raise error unless block.stops_kept\n\n        return stop_again(block, builder, e)", "        raise error", "nil_answers"),
    fault("one refused nil makes every read past an end stop", "../ruby_compiler",
          "behind = builder.nil_slice.behind(error, builder.program, tried: tried_sites(block), noted: block.nil_notes)",
          "behind = Set.new", "nil_answers", "nil_slice"),
    fault("what an earlier reading noted of where a tried nil went is dropped", "../ruby_compiler",
          "following.noting(tried.empty? || !compiling?(builder) ? block.nil_notes : builder.nil_slice.noted_after(builder.program, tried, block.nil_notes))",
          "following.noting(nil)", "nil_slice"),
    fault("a read that shares a place with a tried one stops the game", "../ruby_compiler",
          "block.trying_nil_answers(shared, [Places::SharedNilsTried.new]) unless shared.empty?", "nil", "nil_answers"),
    fault("a read two places from a tried one stops the game", "nil_answers",
          "sharing.each { |site| add_spots_reached(site, held) }", "", "nil_answers"),
    fault("a read stops the game though a line shown before its use is Ruby's to play", "nil_answers",
          "@unproven[site] -= 1 if since.all? { |statement| unseen?(statement, name) }", "@unproven[site] -= 1", "nil_answers"),
    fault("a place one side of || shows is not nil is taken as not nil", "nil_calls",
          "known.product(others).filter_map do |one, other|", "(known + others).filter_map do |one, other|\n          next one unless choice_of(one.value)",
          "nil_operators"),
    fault("a place both sides of || show is not nil is taken as maybe nil", "nil_calls",
          "next one unless several", "next unless several", "either_test_narrows_cost"),
    fault("a place wrapped between a read and its use is taken to show something", "nil_answers",
          "when :set, :add then", "when :set then", "two_reads_then_use_cost"),
    fault("an answer put in a place is not followed there", "kinds", "@builder.nil_answers.flow(value, @handle)", "", "nil_answers"),
    # Order of evaluation.
    fault("the right side of && runs whatever the left gave", "branches", "unless acts?(written) || (made?(@self) && @self.building?)", "unless made?(@self) && @self.building?",
          "tests_and_loops", "nil_operators"),
    fault("a multiple assignment reads its right side as it writes", "walk",
          "return [taken(value(element))] unless element.is_a?(Prism::SplatNode)", "return [value(element)] unless element.is_a?(Prism::SplatNode)", "order"),
    fault("a case reads its subject again for each when", "branches", "subject = node.predicate ? taken(value(node.predicate)) : NO_SUBJECT",
          "subject = node.predicate ? value(node.predicate) : NO_SUBJECT", "order"),
    fault("a parameter is the caller's own place", "methods", "return given unless played?(given)\n", "return given unless choice?(given)\n", "methods"),
    fault("a loop left by a return goes on", "exits", "break_on_exit_flag if left && @loops.last&.played == true", "", "leaving_mid_line"),
    # Two names for one object.
    fault("a second name's holder of a new object is not counted", "object_room", "@unheld.clear unless known", "", "object_rooms"),
    fault("the second place given a new object counts as its only one", "object_room", "@unheld.delete(slot.name) : nil", "@unheld[slot.name] : nil", "object_rooms"),
    fault("an object let go of is free in the same pass", "object_room", "        @holders[slot] = @holders[slot] - 1\n        @made_on[slot] = @pass", "        @holders[slot] = @holders[slot] - 1", "object_rooms"),
    fault("a freed object keeps what its fields hold", "object_room", "let_go_of_freed_fields!(found) if holds_objects?", "", "object_rooms"),
    fault("a row is free while a place holds it", "row_liveness", "(lasts || !free_row?(name, search.statement))", "!free_row?(name, search.statement)", "kept_arrays"),
    fault("a row that a routine's caller reads is free in the routine", "row_liveness", "calls.empty? || calls.any? { |call| live_at?(name, call, [*seen, routine.name]) }", "false", "kept_arrays"),
    fault("there is a row too few", "row_liveness", "        held.size + 1\n", "        held.size\n", "kept_arrays"),
    fault("an Array that outlives what made it is filled again", "array_pools", "(@pools.outlives?(member) || @places", "(@places", "kept_arrays"),
    # What a line is taken to say.
    fault("two make-onces spelled alike are one whatever they read", "once",
          "one.locals.all? { |name, held| same_value?(held, other.locals.fetch(name)) }", "true", "make_once"),
    fault("a make-once is told from another by its text", "once", "source: Once.tree_of(node)", "source: node.slice", "make_once"),
    fault("a table's entries are taken as smaller than they are", "array_table", "values.max + 1 unless", "values.max unless", "array_tables"),
    fault("a division rounds toward zero", "arithmetic", "(number - (number % divisor)) / divisor", "number / divisor", "tests_and_loops"),
    # A check a real build makes, a shape that built before, and bytes.
    fault("a number asked only whether it is there is thrown away", "branches", "        # A number is true whatever it is, so nothing works it out.\n", "        return true\n", "tests_and_loops"),
    fault("a place tested for nil is tested again where it is used", "nil_calls", "def note_present(given) = @builder.note_present(self, taken(given))", "def note_present(given) = given", "nil_places_cost"),
    fault("a copy nothing needs is kept", "methods", "@builder.parameter_copy_variable(like:",
          "@builder.hidden_variable(:copy, like:", "made_objects_cost"),
    # Text with numbers in it in an Array made in the pass, and nil searched for in Arrays of
    # several kinds.
    fault("a pass Array has no list for the numbers inside its text", "made_arrays",
          "        declare_tag if mixed?\n        declare_slots\n", "        declare_tag if mixed?\n", "flag_then_number"),
    fault("compact counts a String that may be nil", "array_making", "items.index { |item| may_be_nil?(", "items.index { |item| or_nil?(", "flag_then_number"),
    fault("a nil is not found in an Array of several kinds", "array_calls", "return mixed_array_includes(node, room, nil) if room.mixed? || room.words?", "return false if room.mixed? || room.words?", "flag_then_number"),
    fault("a line after a refused one crashes the build", "per_frame_verbs", "raise if @ruby_compiler_kept_errors.empty?", "raise", "flag_then_number"),
    # Copies of one routine made one, where no pass gets much longer.
    fault("copied routines are made one whatever a pass gets longer by", "../ir/copied_routines", "LONGER_FOR_SMALLER = 0.1", "LONGER_FOR_SMALLER = 10.0", "copied_routines"),
    fault("copied routines of a short state are weighed with a long state's work", "../ir/pass_estimate", "states = states_of(node)", "states = nil", "copied_routines"),
    fault("copied routines are weighed with a loop of unknown rounds as a long one only", "../ir/pass_estimate", "[1, ROUNDS_WHERE_UNKNOWN, ROUNDS_THAT_FILL_A_PASS].map", "[ROUNDS_WHERE_UNKNOWN, ROUNDS_THAT_FILL_A_PASS].map", "copied_routines"),
    fault("a loop of unknown rounds is never taken to be most of a pass", "../ir/pass_estimate", "[1, ROUNDS_WHERE_UNKNOWN, ROUNDS_THAT_FILL_A_PASS].map", "[1, ROUNDS_WHERE_UNKNOWN].map",
          "../../interpreter/vblank/ir/copied_routines"),
    fault("copies of states that a pass does not run count towards the quick memory", "../ir/copied_routines",
          "@estimates.first.most_run_per_pass(names) * size", "names.size * size", "../../interpreter/vblank/ir/copied_routines"),
    fault("a number handed to a copied routine is weighed as read once in a loop", "../ir/pass_estimate", "note_runs(child, inside, runs)", "note_runs(child, times, runs)", "copied_routines"),
    fault("a number read in a loop's test is weighed as read once", "../ir/pass_estimate",
          "asked_every_round?(node, operand) ? inside : times", "times", "copied_routines"),
    fault("a list read at a number handed over is weighed as any node on the Advance", "../ir/copied_routines",
          "operand == :index ? console.slot_at_variable_nodes : console.variable_read_nodes", "1", "copied_routines"),
    fault("a loop's own index is copied round each call of a copied routine", "../ir/routine_flows",
          "set_first: bit(line.index), ", "", "copied_routines"),
    fault("a number a copied routine sets before it reads it is copied in", "../ir/routine_flows",
          "(@read_after[routine] & ~@must.fetch(routine))", "@read_after[routine]", "copied_routines"),
    fault("a small copy shares with one it is worked out from by a sum", "../ir/shared_slots",
          "@narrow.include?(name) && @chains.loop_if_joined?(name, slot)", "false", "ir/shared_slots"),
    fault("a small copy is weighed without the copies a variable has already", "../ir/shared_slots",
          "def join(name, slot) = @chains.join(name, slot)", "def join(_name, _slot) = nil", "ir/shared_slots"),
    fault("a local's start before the game starts is kept", "../builder", "      drop_pass_local_starts(candidates)\n", "",
          "made_objects_cost"),
    fault("a local's number a later line overwrites is kept", "../builder",
          "      IR::UnneededCopies.drop_overwritten!(@program, candidates)\n", "", "made_objects_cost"),
    fault("a copy of a test is read as a test of the test", "../ir/unneeded_copies",
          "        return become_test(slot.node, working_out) if test_of_test?(slot, working_out)\n", "", "unneeded_copies_cost"),
    fault("a slot held as it is made sets its made-on number", "object_room",
          "          drop_made_on_set(made_on_set, made_in) if made_on_set\n", "", "made_objects_cost"),
    fault("a local nothing reads keeps its variable", "kinds", "          builder.note_pass_local(handle.name) unless lasting\n", "", "methods"),
    fault("a local a changing word was asked of is left out", "walk",
          "          @builder.keep_pass_local(receiver.name) if receiver.is_a?(DSL::Value) && receiver.handle?\n", "", "var_copies"),
    # What stops a walk that knows too little.
    fault("a local set by a line left out reads as nil", "walk", "          refuse_local_left_out!(node, pass_scope(depth), name)\n", "", "unknown_yet"),
    fault("the error of a build that learnt more is raised at once", "../ruby_compiler", "kept = block.is_a?(GameBlock) && block.builder.kept_error", "kept = nil", "unknown_yet"),
    # Procs and known values.
    fault("next in a lambda leaves the code around it", "procs", "@next_answers = true\n        walk_body_for_answer(node, wanted, returns: block.lambda?)", "@next_answers = false\n        walk_body_for_answer(node, wanted, returns: block.lambda?)", "procs"),
    fault("a member by another name is the member of that name", "methods", "def member_named(method) = method.original_name", "def member_named(method) = method.name", "methods"),
    fault("the first of two methods of one name on a line is the other", "source", "found.size > 1 ? at_column(found, method) : found.first", "found.first", "methods"),
    fault("a Proc shared between Ractors is a raw error", "procs", "      rescue ArgumentError\n        nil\n", "      rescue TypeError\n        nil\n", "procs"),
    fault("a Proc's self is its caller's", "procs", "self_object || binding.receiver, arguments", "self_object || @self, arguments", "procs"),
    fault("a proc's parameter is its caller's place", "procs", "[name, parameter(name, arguments[at], node, block: true)]", "[name, arguments[at]]", "procs"),
    fault("an endless Range is counted", "core_effects", "(counted && ends.none?(&:nil?))", "counted", "known_core_methods"),
    fault("a changing word changes the copy of a variable", "walk", "          @builder.var_copies.note_change(receiver, name, place(node))\n", "", "var_copies"),
    fault("a copy of a copy is no copy", "var_copies", "waiting.concat(taken[each_name].to_a)", "waiting.clear", "var_copies"),
    fault("an Array's item is no copy", "var_copies", "when :list_get then [[value.name]]", "when :list_get then []", "var_copies"),
    fault("a changing word changes the number its argument left behind", "walk", "receiver = taken(receiver) unless changed_by_word?(receiver, node.name)", "receiver = taken(receiver)", "var_copies"),
    fault("setup's own error is hidden by a line left out", "per_frame_verbs", "!@ruby_compiler_in_setup && !error", "!error", "unknown_yet"),
    fault("a fault of the compiler's is hidden by a line left out", "per_frame_verbs", " && !error.is_a?(IR::InvariantError)", "", "unknown_yet"),
    fault("a routine a part declares runs as the game", "per_frame_verbs", "self_object: binding.receiver, routine: routine", "routine: routine", "module_methods"),
    # A whole number with a fraction.
    fault("a known number past a fraction is worked with", "fractions", "when :+, :-, *REMAINDERS then refuse_unkept!(number, place)", "when :+, :-, *REMAINDERS then Arithmetic::NONE", "fractions"),
    fault("a known number past a fraction is compared as it wraps", "past_numbers", "when *COMPARED then compared(receiver, name, arguments.first, place)", "when *COMPARED then Arithmetic::NONE", "fractions"),
    fault("a clamp past a fraction wraps", "arithmetic", "number.clamp(*PastNumbers.clamp_ends(number, low, high, place))", "number.clamp(low || IR::Int32::MIN, high || IR::Int32::MAX)", "fractions"),
    fault("a whole number past 32 bits is compared as it wraps", "past_numbers", "number.is_a?(Integer) && !number.between?(IR::Int32::MIN, IR::Int32::MAX)", "false", "past_numbers"),
    fault("the bits of a negative number are taken for a big one", "past_numbers", "refuse_bits!(number, place) if EQUALITY.include?(name) && !beside.fraction?", "", "past_numbers"),
    fault("an Array of fractions holds one that wraps", "array_calls", "return Fractions.past?(value) if room.kind == :fraction", "return false if room.kind == :fraction", "past_numbers"),
    fault("an Array of whole numbers holds one that wraps", "array_calls", "PastNumbers.refuse_bits!(value, place(node))\n        !kept_in_word?(value)", "PastNumbers.refuse_bits!(value, place(node))\n        false", "past_numbers"),
    fault("two parts no local holds are one", "places", "[name, counts[name] += 1]", "[name, 1]", "block_selves"),
    fault("a part no local holds is reached by no path", "places", "search_path(target, queue) || search_path(target, block_self_objects.dup)", "search_path(target, queue)", "block_selves"),
    fault("a place keeps a fraction that wraps", "fractions", "refuse_unkept!(value, place) if value.is_a?(Float)", "nil", "fractions"),
    fault("what is taken away is held to what is added", "fractions", "known.equal?(right) ? -scaled(known) : scaled(known)", "scaled(known)", "fractions"),
    fault("a quotient past a fraction is held at its end", "fractions", "        stop_outside(builder, left, *ends_of_quotient(scaled(right)), :/, place) if right.is_a?(Float)\n", "", "fractions"),
    fault("a fraction divided by a number that comes to 0 goes on", "fractions", "(divisor == 0).record_branch do", "(divisor == 0x7fffffff).record_branch do", "fractions"),
    fault("a remainder by a whole number is taken of the 65536ths", "fractions", "(arguments.first.is_a?(Integer) || name == :modulo)", "name == :modulo", "fractions"),
    fault("to_i rounds down", "arithmetic", "? receiver.truncate : NONE", "? receiver.floor : NONE", "fractions"),
    # A number setup hands a verb that goes on reading it.
    fault("a verb that goes on reading is handed the value Ruby gave", "reading_verbs",
          "what.is_a?(Integer) ? given[what] = walked : settings[what] = walked", "walked", "reading_verbs"),
    fault("a number setup changes after a verb took it starts from the first", "reading_verbs", "next if changed.empty? && @ruby_compiler_places.changed_part(shown.reached).nil?", "next", "reading_verbs"),
    fault("an object setup changes after a verb read it is not looked at", "reading_verbs",
          "changed.empty? && @ruby_compiler_places.changed_part(shown.reached).nil?", "changed.empty?", "reading_verbs"),
    fault("a HUD line under a test of a changing number is decided while building", "reading_verbs",
          "next unless played_test?(setup, test)", "next", "reading_verbs"),
    fault("a HUD line's own when is no test", "reading_verbs", "return node.conditions if node.is_a?(Prism::WhenNode)", "return [] if node.is_a?(Prism::WhenNode)", "reading_verbs"),
    fault("a number worked out in steps is worked out once", "reading_verbs", "return walked unless recorded_since?(mark)", "return walked", "reading_verbs"),
    fault("a block of setup handed a changing number hands a constant", "reading_verbs",
          "played ||= played_block_inputs?(site, file, setup_depth)", "", "reading_verbs"),
    fault("words that read what the game changes are drawn as Ruby holds them", "setup_word_tests",
          "raise_words_not_followed!(words) unless played_reads(words.setup, words.node).empty?", "nil", "words_setup_holds"),
    fault("words made in setup from a changed number are not warned about", "setup_word_tests",
          "return MadeFromChangedName.new(place: words.place, made_on: write.location.start_line, name: name) if name", "name",
          "ir/guardrails/ir_guardrail_words_made_from_changed_name"),
    fault("words a method makes from a changed field are not warned about", "setup_word_tests",
          "return ReadByMethod.new(place: words.place, method_name: method_name, name: field) if field", "field",
          "ir/guardrails/ir_guardrail_words_made_from_changed_name"),
    fault("words handed a changed number on the line are not warned about", "setup_word_tests",
          "HandedChangedName.new(place: handed.place, handed_to: handed.method_name, name: name) if name", "nil",
          "ir/guardrails/ir_guardrail_words_made_from_changed_name"),
    fault("a local of a method setup calls is taken as a constant", "reading_verbs",
          "copied = !words?(name, each) && reads_handed_copy?(node, binding)", "copied = false", "reading_verbs"),
    fault("a number a method of setup is handed is taken as a part", "reading_verbs",
          "HANDED_AS_COPIES.any? { |kind| held.is_a?(kind) }", "false", "reading_verbs"),
    # What a once may do while building, read from its code.
    fault("a once runs while building whatever its code does", "once", "        reason ||= list.reason(once_code(node))\n", "", "once_allow_list"),
    fault("a once that hands a verb a part of the game's is watched in its own methods alone", "once_allow_list", "@asked_verb = true", "@asked_verb = false", "once_traces"),
    fault("a once that makes what the game also makes as it plays is watched in its own methods alone", "once_allow_list",
          "@made_kinds.any? { |kind| @builder.room_class?(kind) }", "false", "once_traces"),
    fault("a once whose method makes what the game also makes as it plays is watched in its own methods alone", "once_allow_list",
          "@made_kinds << kind", "@made_kinds << kind if frame.equal?(@top)", "once_traces"),
    fault("a once that may read a field not made yet is watched in its own methods alone", "setup_watch", "methods = nil if @watched.any?", "nil", "once_traces"),
    fault("a once is held to what another thread reads", "setup_watch", " if Thread.current.equal?(thread)", "", "once_traces"),
    fault("an item's own method is taken for the one its class has", "once_allow_list",
          "return true unless Kernel.instance_method(:singleton_methods).bind_call(object).empty?", "nil", "once_traces"),
    fault("an item's own private method is taken for the one its class has", "once_allow_list",
          "bind_call(object, name).owner != kind.instance_method(name).owner", "bind_call(object, name).nil?", "once_traces"),
    fault("a method the game gave nil, true or false is not watched in a once", "once_allow_list",
          "methods unless game_method_of_rubys_missed?(methods)", "methods", "once_traces"),
    fault("a method of the game's that Ruby calls by itself is not watched in a once", "once_allow_list", "(@asked_names | ASKED_BY_RUBY)", "@asked_names", "once_traces"),
    fault("a size of the game's that Ruby asks a Range for is not watched in a once", "once_allow_list", "default size nil?]", "default nil?]", "once_traces"),
    fault("a default of the game's that Ruby asks a Hash for is not watched in a once", "once_allow_list", "default size nil?]", "size nil?]", "once_traces"),
    fault("a nil? of the game's that Ruby asks for is not watched in a once", "once_allow_list", "default size nil?]", "default size]", "once_traces"),
    fault("a new of the game's asked of nil is not watched in a once", "once_allow_list", "@asked_names |= [:new]", "nil", "once_traces"),
    fault("a method of a String's own is not watched in a once", "once_allow_list", "@calls_missed ||= kind == String && own_methods?(object, kind)", "nil", "once_traces"),
    fault("a once is watched on the whole process for any method the game gave nil", "once_allow_list",
          "rubys_methods_of_game(name).any? { |found| !methods.include?(found) }", "true", "once_traces"),
    fault("a constant from const_missing is taken for one that stays", "once_allow_list", "@calls_missed ||= !scope.const_defined?(name)", "nil", "once_traces"),
    fault("a return in a once ends the once alone", "once", '"proc \\\\\n#{\' \' * block', '"lambda \\\\\n#{\' \' * block', "once_traces"),
    fault("a once's own blocks are not held to what the game changes", "setup_watch", "text.insert(at, ", "nil && text.insert(at, ", "once_traces"),
    fault("a block in the text of a heredoc is looked for in the once above it", "setup_watch", "return nil if at > text.bytesize", "", "once_traces"),
    fault("an empty block in a once gives what the watch gives", "setup_watch", "binding: binding))\n        nil\n", "binding: binding))\n        1\n", "once_traces"),
    fault("a once changes a part it did not make while building", "once_allow_list", "owner.held == :made or disallow!", "true or disallow!", "once_allow_list"),
    fault("a local set to two kinds is read as the first", "once_allow_list", "check_assumed!(@top.assumed)", "check_assumed!([])", "once_allow_list"),
    fault("a field set to two kinds is read as the first", "once_allow_list", "check_assumed!(@field_reads)", "check_assumed!([])", "once_allow_list"),
    fault("a once changes a local around it while building", "once_allow_list",
          'disallow!("changes `#{name}`, a local of the code around it") unless frame.own.include?(name)', "", "once_allow_list"),
    fault("a core method that changes its receiver changes one the once did not make", "once_allow_list",
          "plain && !rule.needs.include?(:made) or", "plain or", "once_allow_list"),
    fault("a core method asks a value with the game's code inside", "once_allow_list", "plain_value?(receiver.object, 0)", "true", "once_allow_list"),
    fault("an item pushed is taken as the Array's kind", "once_allow_list",
          "when :same_items then positional.all? { |each| item_fits?(receiver, each) }", "when :same_items then true", "once_allow_list"),
    fault("a frozen Array the once made is still changeable", "once_allow_list", "when :frozen then receiver.with(held: :fixed)", "when :frozen then receiver", "once_allow_list"),
    fault("any verb runs in a once while building", "once_allow_list", "DECLARATIONS.include?(name) or", "true or", "once_allow_list"),
    fault("a private method is followed", "once_allow_list", 'disallow!("calls `#{name}`, which is private") if explicit && visibility', "", "once_allow_list"),
    fault("a block handed to a game method is not read", "once_allow_list", "        own_block(block, frame, yielded.empty? ? [nil] : yielded)\n", "", "once_allow_list"),
    fault("a core method reads any object setup made", "once_allow_list", "refuse_contents_read!(receiver, name, rule) unless", "nil unless", "once_allow_list"),
    fault("a game class's own each is taken as Ruby's", "once_allow_list", "[Enumerable, Comparable].include?(found.owner) &&", "false &&", "once_allow_list"),
    fault("rescue in a once is read as its body", "once_allow_list", 'disallow!("uses `rescue` or `ensure`")', "nil", "once_allow_list"),
    fault("a part put in a String is taken as Ruby's own words", "once_allow_list", "plain?(value(part.statements, frame)) or", "value(part.statements, frame) or", "once_allow_list"),
    fault("a part keying a Hash is taken as Ruby's own hash", "once_allow_list", "elements.each { |each| plain?(value(each.key, frame)) or", "elements.each { |each| value(each.key, frame) or", "once_allow_list"),
    fault("a field set by ||= before any line is read as nil after", "once_allow_list", "entry[1] = given if entry && UNSET.equal?(entry[1])", "", "once_allow_list"),
    fault("a member a Struct reads is no member", "once_allow_list", "return field if ruby_own?(found) &&", "return nil if ruby_own?(found) &&", "once_allow_list"),
    fault("an object with no Kernel is reached as any other", "places", "unless Kernel === object # rubocop:disable Style/CaseEquality -- any object, a BasicObject too\n\n          held = held_copy", "if false\n\n          held = held_copy", "once_allow_list"),
    fault("a constant read off a value is looked up where it is written", "setup_watch", " || SetupWatch.read_off_value?(node)", "", "once_allow_list"),
    fault("a block's names stay the once's own after the block", "once_allow_list", "        frame.own = own\n        type\n", "        type\n", "once_allow_list"),
    fault("an item written to an Array the once made is taken as its kind", "once_allow_list",
          "when :index_and_item then positional.size == 2 && kind_of(positional.first) == Integer && item_fits?(receiver, positional.last)",
          "when :index_and_item then true", "once_allow_list"),
    fault("a sum adds what its block gives unread", "once_allow_list", "needs != rule.needs && !plain?(given)", "needs != rule.needs && false", "once_allow_list"),
    # The lines below the game loop, which Ruby never runs.
    fault("a line below the loop is let run", "per_frame_verbs", "@ruby_compiler_below_loop ||= BelowLoop.new", "@ruby_compiler_below_loop ||= nil && BelowLoop.new", "below_loop"),
    fault("a statement in a declaration's block is taken as one of its line", "below_loop",
          "starting.reject { |each| starting.any? { |other| !other.equal?(each) && inside?(each, other) } }", "starting", "below_loop"),
    fault("a worked-out name is taken as a declaration's", "below_loop", "LITERALS.any? { |kind| node.is_a?(kind) }", "true", "below_loop"),
    fault("code after the loop on its line is not looked at", "below_loop", "return false if after\n", "", "below_loop"),
    fault("the loop of another game on the line is the one looked at", "below_loop",
          "statements.find { |path| in_setup_file && inside?(path.last, setup.node) } || statements.first", "statements.first", "below_loop"),
    fault("a method that runs the loop is taken to settle it", "below_loop",
          "in_game_block: in_setup_file && scope.location.start_offset == setup.node.location.start_offset", "in_game_block: true", "below_loop"),
    fault("the game's block is asked about the line that ran it", "below_loop",
          "in_game_block: in_setup_file && scope.location.start_offset == setup.node.location.start_offset", "in_game_block: false", "below_loop"),
    fault("a part's initialize is looked for as a call of that name", "below_loop", "CALLED_AS.fetch(name, name)", "name", "below_loop", "block_selves"),
    fault("an Array of worked-out values is taken as a plain setting", "below_loop",
          "when Prism::ArrayNode then node.elements.all? { |each| literal?(each) }", "when Prism::ArrayNode then true", "below_loop"),
    # What setup changes outside the game, put back before each build after the first.
    fault("nothing outside is put back", "../ruby_compiler", "return outside.put_back!(setup) if outside", "return if outside", "outside_state"),
    fault("an Array is not put back", "outside_state", "when Array then Array.instance_method(:replace)", "when Array then nil && Array.instance_method(:replace)", "outside_state"),
    fault("a Hash is not put back", "outside_state", "when Hash then put_back_hash(object, items)", "when Hash then nil", "outside_state"),
    fault("a Hash's default block is lost", "outside_state", "made.default_proc = default_proc if default_proc", "nil", "outside_state"),
    fault("a String is not put back", "outside_state", "when String then object.replace", "when String then nil && object.replace", "outside_state"),
    fault("a Struct is not put back", "outside_state", "when Struct then items.each_with_index", "when Struct then nil && items.each_with_index", "outside_state"),
    fault("a Set is not put back", "outside_state", "when Set then object.replace(items)", "when Set then nil", "outside_state"),
    fault("a variable set since is kept", "outside_state", "object.remove_instance_variable(name) unless variables.key?(name)", "nil", "outside_state"),
    fault("a class variable set since is kept", "outside_state", "owner.remove_class_variable(name) unless was.key?(name) || class_variable_pair(owner, name).empty?", "nil", "outside_state"),
    fault("a block's locals are not put back", "outside_state", "return was.each { |name, value| object.binding.local_variable_set(name, value) } if Proc === object",
          "return if Proc === object", "outside_state"),
    fault("a constant set since is kept", "outside_state", "module_exec { remove_const(short.to_sym) }", "itself", "outside_state"),
    fault("a local around the game's block is not put back", "outside_state", "queue = [[setup, \"a local around the game's block\"], ", "queue = [",
          "outside_state"),
    fault("a constant named off a value is taken as nothing", "outside_reach", "        @everything = true\n        nil\n", "        nil\n", "outside_state"),
    fault("a global setup names is not noted", "outside_reach", "when :global then @globals << text.to_sym and []", "when :global then []", "outside_state"),
    fault("a block around setup is not read", "outside_reach", "trees.concat(held.grep(Proc)", "trees.concat([] || held.grep(Proc)", "outside_state"),
    fault("the methods of a class setup names are not read", "outside_reach", "return [] unless Module === kind && @classes.add?(kind)",
          "return []", "outside_state"),
    fault("per-frame code is read as setup", "outside_reach", "return per_frame_names(node, found) if", "nil if", "outside_state"),
    fault("a reading method is taken as a change", "outside_state", "return false if READING.include?(original)\n", "", "outside_state"),
    fault("a plain Object is taken as one whose state Ruby does not show", "outside_state", " || object.class.equal?(Object)", "", "outside_state"),
    fault("a module's ancestors are not looked at", "outside_state", "object.ancestors.drop(1).map", "[].map", "outside_state"),
    fault("a class with no name is no game's", "outside_reach", "return file_naming(kind) unless kind.name.nil?", "return file_naming(kind)", "outside_state"),
    fault("a helper outside the game's folder is no game's", "outside_state",
          "def games?(file) = !file.nil? && !BelowLoop::NOT_THE_GAMES.match?(File.expand_path(file)) && File.file?(file)",
          "def games?(file) = !file.nil? && File.expand_path(file).start_with?(@folder)", "outside_state"),
    fault("a global is not put back", "outside_state", 'TOPLEVEL_BINDING.eval("#{name} = vblank_global_value")', "nil", "outside_state"),
    fault("an object whose state Ruby does not show is not noted when asked of", "outside_state", "@touched.store(point.self, true)", "nil",
          "outside_state"),
    fault("a String is compared by which object it is", "outside_state", "Copy.new(value: String.new(object))", "object", "outside_state"),
    fault("a module is taken as deeply frozen", "outside_state", "return games?(OutsideReach.file_of(object)) if Module === object", "nil", "outside_state"),
    fault("an object whose state Ruby does not show is taken as unchanged", "outside_state", "[Unseen.new(object: object)]", "[]", "outside_state"),
    # Keywords of the game's own methods.
    fault("a keyword the method does not take is taken", "methods", "return if names.empty?", "return", "methods"),
    fault("keywords given to a method that takes none are walked", "methods", "which takes none,\") if parameters.nil? || (parameters.keywords.empty? && parameters.keyword_rest.nil?)",
          "which takes none,\") if false", "methods"),
    fault("a keyword's default reads none of the parameters before it", "methods", "keywords.fetch(keyword.name) { in_scope(locals) {",
          "keywords.fetch(keyword.name) { in_scope({}) {", "methods"),
    fault("the keywords of a call are left behind", "methods", "walk.call_method(given, node, wanted: answer_wanted?(node, method), keywords: given_keywords)", "walk.call_method(given, node, wanted: answer_wanted?(node, method), keywords: {})", "methods"),
    fault("a lambda's keywords are left behind", "procs", "{ proc_locals(block, arguments, node, keywords) }", "{ proc_locals(block, arguments, node, {}) }", "procs"),
    # A Symbol or a block handed on to a walk of Ruby's own.
    fault("a walk that hands two values takes a handed block", "own_blocks", "ONE_VALUE_WALKS.include?(name) : false", "true : false", "own_blocks"),
    fault("a Hash's pairs take a handed block", "own_blocks", "return HASH_ONE_VALUE_WALKS.include?(name) if", "return true if", "own_blocks"),
    fault("a walk given an argument takes a handed block", "own_blocks", "unless node.arguments.nil? && one_value_walk?", "unless one_value_walk?", "own_blocks"),
    fault("a block read from anything but a local is handed on", "own_blocks",
          "return false unless argument.expression.is_a?(Prism::LocalVariableReadNode)", "", "own_blocks"),
    fault("a handed block's read is taken for a block kept", "own_blocks", "return if @block_reads.key?(node) || HandedBlocks.handed_read?(node)",
          "return if @block_reads.key?(node)", "own_blocks"),
    fault("a Symbol reaches a protected method from inside its class", "methods",
          "return !method.owner.public_instance_methods(false).include?(method.name) if HandedBlocks.symbol_call?(node)", "", "own_blocks"),
    fault("nil handed on is taken for a block", "own_blocks", "!block_handed_on(argument).nil?", "true", "own_blocks"),
    # A method's ensure.
    fault("an ensure that can stop is built", "methods", "unless lines.all? { |line| plain_setting?(line) }", "unless true", "methods"),
    fault("a rescue is taken for an ensure", "methods", "if body.rescue_clause || body.else_clause", "if false", "methods"),
    fault("an ensure is walked only where the body runs to its end", "methods",
          "          ensure\n            clause.statements && statement(clause.statements)\n          end\n        settled",
          "          end\n        clause.statements && statement(clause.statements)\n        settled", "methods", "own_blocks"),
    fault("the answer of a method with an ensure is read after the ensure", "methods", "            taken(yield)\n          ensure", "            yield\n          ensure",
          "methods"),
    # A part's class, and the constants reached through it.
    fault("the class of a part setup made is refused", "making", "when :nil?, :class then", "when :nil? then", "methods"),
    fault("Owner::X is looked for in Owner alone", "walk", "owner.ancestors.take_while { |each| !each.equal?(Object) }.find", "[owner].find", "methods"),
    fault("a path to a name not defined raises in place of the rule's refusal", "walk", "holder ? holder.const_get(node.name, false) : NOT_WRITTEN",
          "(holder || owner).const_get(node.name, false)", "game_block"),
    fault("a constant outside the game's folder that is no number is read", "constants",
          "def plain_value?(value) = PLAIN_VALUES.any? { |kind| value.instance_of?(kind) }", "def plain_value?(value) = true", "game_block"),
    fault("a number constant outside the game's folder is refused", "walk", "return written if !written.equal?(NOT_WRITTEN) && Constants.plain_value?(written)",
          "", "game_block"),
    # return and break out of a block given to a game's method.
    fault("a way out of a block under a test or in a loop the game makes is taken at once", "own_blocks",
          "@builder.statement_mark.container.equal?(@running.container) &&", "", "own_blocks"),
    fault("a return out of a block under a test of its method is taken at once", "own_blocks", "def known_way_out? = @played_depth.zero? && @exit.taken.zero?",
          "def known_way_out? = true", "own_blocks"),
    fault("a break gives the call nothing", "own_blocks", "throw @running.broken, answer", "throw @running.broken, nil", "own_blocks"),
    # Which part a place of setup belongs to.
    fault("a local of setup joins the part open when the walk declares it", "places",
          "@variables[key] = @builder.with_part_owners(owners) do\n          kept_start(@builder.noting_lasting_places { Kinds::Variable.started(@builder, key.name,",
          "@variables[key] = begin\n          kept_start(@builder.noting_lasting_places { Kinds::Variable.started(@builder, key.name,", "setup_parts"),
    fault("a local first set under a test takes the part open there", "setup_parts", "if assigns?(line, name)", "if true", "setup_parts"),
    fault("a part line in a method is taken as a line of the game block", "setup_parts", "return if part_calls == @part_lines && @named_parts", "return if true", "setup_parts"),
    fault("an object setup may swap gives its field the part of its line", "setup_parts", "placed_writes_of(name) == 1 && ", "", "setup_parts"),
    fault("an Array put back is made empty", "per_frame_verbs", "pushes.each { |push| record(push.copy) }", "", "setup_parts"),
    # Counted walks.
    fault("an exclusive Range walked by a step ends a step short", "loops", "range.exclude_end? ? short_of_end : range.end", "range.exclude_end? ? range.end - by : range.end", "tests_and_loops"),
    fault("an exclusive Range walked by a negative step goes past its end", "loops", "by.negative? ? range.end + 1 : range.end - 1", "by.negative? ? range.end - 1 : range.end - 1", "tests_and_loops"),
    fault("with_index counts from nought whatever it is given", "loops", "[*walked_values, index_from(node, index, offset)]", "[*walked_values, index]", "counted_walk_shapes"),
    fault("the answer of a step walked by each is kept", "loops", "refuse_not_built!(node, \"The answer of `each` on `step`\") unless unused?(node)", "", "counted_walk_shapes"),
    fault("a name taken apart past the end of its Array is refused", "walk", "taken_apart(node, left.is_a?(Prism::MultiTargetNode) ? left : left.name, items[at])",
          "taken_apart(node, left.is_a?(Prism::MultiTargetNode) ? left : left.name, items.fetch(at))", "counted_walk_shapes"),
    # A proc made in per-frame code.
    fault("a proc made on the pass writes its locals with no variable made first", "own_blocks", "        ready_locals_of!(node, made)\n", "", "procs"),
    fault("a proc made on the pass is kept in a local of setup", "own_blocks", "unless pass_local?(node.depth)\n          raise Refused.at(place(node), \"A proc made as the game plays",
          "if false\n          raise Refused.at(place(node), \"A proc made as the game plays", "procs"),
    fault("a proc called inside a walk reads the walk's own scopes as its own", "own_blocks", "walk.enter_own_block(@scopes.first(made_in),", "walk.enter_own_block(@scopes,", "procs"),
    fault("a lambda made on the pass is walked as a proc", "own_blocks", "lambda = @running.kind == :lambda", "lambda = false", "procs"),
    # A local first set to a known value under a played test.
    fault("a local known on a side is never made the variable code after reads", "branches", "          make_known_on_side_variables!\n", "", "tests_and_loops"),
    # VBlank's verbs and their blocks in per-frame code.
    fault("an Array the game changes is handed to a verb with a block", "loops", "any?(ArrayRoom)", "any?(Prism::Node)", "frame_arrays"),
    fault("a written-out Array is handed to a verb with a block as the walk's own", "loops",
          "        arguments = arguments.map { |given| verb_argument(node, node.name, given) }\n", "", "verbs_in_game_code"),
    fault("a VBlank value's readers are walked as the game's own methods", "core_effects", "PURE[receiver.class] || LIBRARY_READERS[receiver.class]", "PURE[receiver.class]", "verbs_in_game_code"),
    fault("a sprite's writer is handed a number it does not place", "walk",
          ") if sprite_writer?(receiver, name)", ") if false", "sprite_places"),
    fault("a sprite's assignment gives a working-out read after the store", "walk", "copy.write_value(given) } : given\n        (name == :x=", "copy.write_value(given) } : given\n        kept = given\n        (name == :x=", "sprite_places"),
    fault("a bare name that is no local is refused, not Ruby's NameError", "walk",
          "        return name_error_stop(node) if node.variable_call? && @self.equal?(@builder) && !@builder.respond_to?(node.name, true)\n", "", "errors"),
    # A scene written as a class.
    fault("the scene that ran is still up on the next pass", "per_frame_verbs", "          emit_scene_pass_start\n", "", "scene_classes"),
    fault("a pass with no update shows no scene", "per_frame_verbs",
          "        record(IR::Build.set(@ruby_compiler_scene_ran.node.name, IR::Build.int(0))) if @ruby_compiler_scene_ran\n",
          "        record(IR::Build.set(@ruby_compiler_scene_ran.node.name, IR::Build.int(0))) if @ruby_compiler_scene_ran\n" \
          "        record(IR::Build.set(@ruby_compiler_scene_up.node.name, IR::Build.int(0))) if @ruby_compiler_scene_up\n", "scene_classes"),
    fault("a scene's numbers are in no part open at its scene line", "per_frame_verbs", "owners = [name, *part_owners_here].uniq", "owners = [name]", "scene_classes"),
    fault("a second scene run in a pass goes on", "per_frame_verbs",
          "IR::Build.binop(:!=, IR::Build.var_ref(@ruby_compiler_scene_ran.node.name), IR::Build.int(0))", "IR::Build.int(0)", "scene_classes"),
    fault("a verb asked of a scene is asked of the scene", "walk",
          "        receiver = scene_or_game(node, receiver, name) if receiver.is_a?(DSL::Scene)\n        return picked_name_call", "        return picked_name_call", "scene_classes"),
    fault("a verb with a block asked of a scene is asked of the scene", "loops",
          "        receiver = scene_or_game(node, receiver, node.name) if receiver.is_a?(DSL::Scene)\n", "", "scene_classes"),
    fault("a scene's own method is asked of the game", "walk", "        return scene if scene.class.answers_itself?(name)\n", "", "scene_classes"),
    fault("a scene's update runs inside another scene", "walk", "        if @routine\n          raise Refused.at(place(node), \"`update` of a scene", "        if false\n          raise Refused.at(place(node), \"`update` of a scene", "scene_classes"),
    fault("a scene's own number belongs to no part", "places", "        owners = @builder.scene_object_owners[object] and return owners\n", "", "scene_classes"),
    fault("keep part: puts back nothing the compiler checks", "per_frame_verbs",
          "        @ruby_compiler_part_resets << Messages::AuthorSource.author_file_and_line\n",
          "", "setup_parts"),
    # A constant nobody defined: Ruby's NameError where the line runs.
    fault("a name not defined is refused by the rule, not stopped in Ruby's words", "walk",
          "missing_constant_stop(node, Constants.missing_words(name, @found.nesting)) unless Constants.found?(name, @found.nesting)", "", "errors"),
    fault("a name not defined is named without the module around the line", "constants",
          "inner.nil? || inner.equal?(Object) ? name :", "true ? name :", "errors"),
    fault("Owner::X not defined raises out of the compiler", "walk",
          "        unless constant_holder(owner, node.name) || Constants.answers_missing?(owner)\n", "        if false\n", "errors"),
    fault("a once's path to a name not defined raises out of the compiler", "once_allow_list",
          "unless owner.is_a?(Module) && path_defined?(owner, node.name)", "if false", "errors"),
    fault("a once's path through a module finds the top's constants", "once_allow_list",
          "owner.ancestors.take_while { |each| !each.equal?(Object) }.any?", "owner.ancestors.any?", "errors"),
    fault("a name a class answers with its own const_missing stops the game", "constants",
          " || answers_missing?(inner)\n", "\n", "errors"),
    fault("::X not defined is named with the module around the line", "walk",
          "Constants.missing_words(node.name, [])", "Constants.missing_words(node.name, @found.nesting)", "errors"),
    # The refused lines of one build, listed.
    fault("a line walked twice is named twice for two kinds", "per_frame_verbs",
          "def kept_error_key(error) = error.message[Refused::PLACE] || error.message", "def kept_error_key(error) = error.message",
          "unknown_yet"),
    fault("a once's advice is lost for a line of a method it calls", "once",
          "        @builder.walking_whole(&)\n", "        yield\n", "unknown_yet"),
    fault("a line reading a refused line's local is named too", "per_frame_verbs",
          "        return if error.is_a?(Refused::LeftOut) && !@ruby_compiler_kept_errors.empty?\n", "", "unknown_yet"),
    # The walks of an Array written out as `each`.
    fault("a walk of objects leaves with a break the game decides", "array_calls",
          "receiver.all? { |item| !played?(item) && ArrayTable::KINDS.key?(Kinds.of(item)) }", "true", "array_walks"),
    fault("a walk of objects asks the block again once it has found", "array_walks",
          "items.each { |\#{item}| if !\#{done} && \#{test} then", "items.each { |\#{item}| if \#{test} then", "array_walks"),
    fault("min keeps a later item the block answers 0 for", "array_walks",
          "way = as == :min ? \"<\" : \">\"", "way = as == :min ? \"<=\" : \">=\"", "array_walks"),
    fault("a block's write to a local outside it is not refused", "array_walks",
          "return node.depth > scopes if", "return node.depth > scopes + 1 if", "array_walks"),
    fault("a walk's block that grows an Array is built", "array_calls",
          "          refuse_change_in_walk!(node) if @walks_open&.any?\n", "", "array_walks"),
    # Frozen Arrays of records, read as a table for each field.
    fault("a record from the tables answers equal? as a copy does", "making",
          "        return refuse_identity!(node, made, name) if [made, other].any? { |each| made?(each) && each.from_records? }\n", "",
          "array_records"),
    fault("a record of a class in a room is read from the tables", "array_records", " && !@builder.room_class?(array.first.class)", "",
          "array_records"),
    fault("a record's place past the end is read", "array_records",
          "at = array_place(node, first, given) { no_record_message(node, name) } or return nil", "at = given", "array_records"),
    # Arrays of a game's objects, kept as slots of their room.
    fault("an object written over is still held by the Array", "object_array_room",
          "        object_room.let_go!(object_room.stepped(:slot, read_number(at)))\n", "", "object_arrays"),
    fault("an object added is not held by the Array", "object_array_room", "        object_room.hold!(number, by: -> { list_names })\n        @added_to", "        @added_to",
          "object_arrays", "array_reorders"),
    fault("an object popped is still held by the Array", "object_array_room", "        let_go_at(from == :front ? 0 : size - 1)\n", "", "object_arrays"),
    fault("an Array's objects are taken as slots one after another wherever they are", "object_array_room",
          "numbers.each_cons(2).all? { |one, other| other == one + 1 } ? numbers.first : nil", "numbers.first", "object_arrays"),
    fault("an object's slot read from the Array's list is a field's place", "object_array_room",
          "def read(at) = Kinds::Made.in_room(object_room, read_number(at))", "def read(at) = Kinds::Made.in_room(object_room, at)",
          "object_arrays"),
    # Taking items out of the middle, and sorting.
    fault("delete_at moves one item too many", "array_reorders", "@builder.repeat(room.size - at - 1) do", "@builder.repeat(room.size - at) do",
          "array_reorders"),
    fault("delete_if keeps an object it took out", "array_reorders",
          "        room.let_go_slot(item.slot_number) if objects\n",
          "", "array_reorders"),
    fault("delete_if keeps every item", "array_reorders", "delete_or_keep(room, deleted, at, kept, item)\n        end\n        room.truncate(kept)\n", "delete_or_keep(room, deleted, at, kept, item)\n        end\n", "array_reorders"),
    fault("a sort never compares with the first item", "array_reorders", "@builder.repeat(round + 1, stop_when: placed == 1) do",
          "@builder.repeat(round, stop_when: placed == 1) do", "array_reorders"),
    fault("a sort_by! keeps the keys where they were", "array_reorders", "            keys[at + 1] = keys[at] if keys\n", "", "array_reorders"),
    fault("a sort! block's answer is read the other way round", "array_reorders", "order > 0 # rubocop", "order < 0 # rubocop", "array_reorders"),
    fault("a room holds only what its Arrays hold, though a pass takes out and adds", "per_frame_verbs",
          "(2 * places.objects_held(kind.name))", "places.objects_held(kind.name)", "object_arrays"),
    fault("a field of a room's object may not hold a sprite", "object_room", " || Kinds.read_only_handle?(value) || ", " || ", "object_arrays"),
    # Arrays of Structs drawn as sprites.
    fault("delete_if of things drawn as sprites takes none out", "drawn_arrays", "deleted.record_branch { instance.remove }",
          "deleted.record_branch { nil }", "drawn_arrays"),
    fault("an object kept by a name is added to an Array drawn as sprites", "drawn_arrays", "value.value? && value.fresh? &&", "value.value? &&",
          "drawn_arrays"),
    fault("a thing drawn as a sprite answers none of a pool thing's verbs", "drawn_arrays", "&& THING_VERBS.include?(name) &&", "&& false &&",
          "drawn_arrays"),
    fault("shift on an Array drawn as sprites takes a thing out where there is none", "../dsl/pool",
          "Build.if_(Build.binop(:!=, head, Build.int(NONE)),", "Build.if_(Build.int(1),", "drawn_arrays"),
    fault("a draw order given an Array drawn as sprites is dropped", "per_frame_verbs", "          draw_in_order(*pools, **settings, &key)\n", "",
          "drawn_arrays"),
    fault("a walked object is read from the Array where the block uses it", "walk", "        return slot_local(given) if slot_read?(given)\n", "",
          "object_arrays"),
    fault("an Array drawn as sprites is moved inside its own walk", "drawn_arrays", "        return unless array.walking?\n", "        return\n",
          "drawn_arrays"),
    fault("a routine that moves an Array drawn as sprites is called inside its walk", "../ruby_compiler",
          "      builder.refuse_drawn_moves_in_walks!\n", "", "drawn_arrays"),
    fault("a routine reached through another is taken as not moving the Array", "per_frame_verbs",
          "routine_reaches?(edges, walk_call.to, routine)", "Array(walk_call.to).include?(routine)", "drawn_arrays"),
    fault("a field of a thing drawn as a sprite never learns it holds fractions", "drawn_arrays",
          "if given == :fraction && kept == :number", "if false", "drawn_arrays"),
    fault("a field of a thing drawn as a sprite takes a whole number where it holds fractions", "drawn_arrays",
          "return value if given == kept && !value.nil?", "return value if (given == kept || kept == :fraction) && !value.nil?", "drawn_arrays"),
    fault("an Array of things drawn as sprites is a room's, which draws none", "places",
          "        return @array_rooms[array] = drawn_array(array, drawn, path, place) if drawn\n", "", "drawn_arrays"),
    fault("reverse_each of things drawn as sprites walks from the oldest", "drawn_arrays",
          "newest_first: name == :reverse_each", "newest_first: false", "drawn_arrays"),
    fault("a drawn Struct setup made and named is looked for as a constant", "per_frame_verbs",
          "@ruby_compiler_drawn_classes&.find { |kind| kind.name == name } || Object.const_get(name)", "Object.const_get(name)", "drawn_arrays"),
    fault("an Array drawn as sprites is drawn in front of the sprites setup made after it", "per_frame_verbs",
          "@sprite_objects[@sprite_objects.index { |each| each.equal?(place) }, 1] = declared", "@sprite_objects.concat(declared)", "drawn_arrays"),
    fault("a draw order is given its Arrays' pools before the routines that add to them are built", "per_frame_verbs",
          "      def finalize_scene_sprite_handover\n        (@ruby_compiler_boot_calls", "      def finalize_program\n        (@ruby_compiler_boot_calls",
          "drawn_arrays"),
    fault("put_in_layer on things drawn as sprites drops the number that picks the layer", "drawn_arrays",
          "array.pool.put_in_layer(settled(arguments.first, node), showing: showing)",
          "array.pool.put_in_layer(settled(arguments.first, node))", "drawn_arrays"),
    fault("put_in_layer on an Array nothing adds to is refused", "array_calls",
          "        return receiver if name == :put_in_layer && unfilled_drawn_array?(receiver)\n", "", "drawn_arrays"),
    fault("reverse_each of an Array the game changes walks from the first", "array_calls",
          "when :reverse_each then ->(at) { [room.read((at * -1) + (room.size - 1))] }", "when :reverse_each then ->(at) { [room.read(at)] }",
          "arrays"),
    fault("reverse_each of an Array setup made walks from the first", "loops",
          "walked_item(node, receiver, (at * -1) + last)", "walked_item(node, receiver, at)", "arrays"),
    fault("reverse_each whose block changes the size is walked", "array_calls",
          "refuse_not_built!(node, \"`reverse_each` on an Array whose size its block changes\") if name == :reverse_each",
          "nil", "arrays"),
    fault("a scene class line hands its settings to initialize", "per_frame_verbs",
          "given_keywords = given_keywords.except(*SCENE_SETTINGS)", "settings = {}", "scene_classes"),
    fault("a method of the game's own named as Kernel's spawn is refused", "walk",
          "|| method_written_by_game?(@self, node.name)", "", "game_block"),
    fault("a thing drawn as a sprite handed to a method's block is refused", "own_blocks",
          "plain_given?(given) || pool_thing?(given) || made?(given)", "plain_given?(given)", "drawn_arrays"),
    fault("a setup Array cut or joined in per-frame code is refused", "core_effects",
          "          return true if ARRAY_SHAPE.include?(name)\n", "", "array_walks"),
    fault("setup data in words compared in per-frame code is refused", "core_effects",
          "return true if ARRAY_OF_WORDS.include?(name) && words?(receiver) &&", "return true if false &&", "array_walks"),
    fault("a Hash whose default is made by a block is read while building", "core_effects",
          "value.instance_of?(Hash) && value.default_proc.nil? &&", "value.instance_of?(Hash) &&", "known_hashes"),
    fault("a setup Hash is read while building at a key with its own eql", "core_effects",
          "words?(receiver) && arguments.all? { |given| words?(given) } if receiver.instance_of?(Hash)",
          "words?(receiver) if receiver.instance_of?(Hash)", "known_hashes"),
    fault("a light's shape is recorded as setup's Ruby", "per_frame_verbs",
          "super(light, &game_answer_block(&block))", "super(light, &block)", "light_shapes_on_the_advance"),
    fault("a drawn Array of a part of a class inside a module is named with two underscores", "places",
          "place_label(path).to_s.squeeze(\"_\").delete_suffix(\"_\").to_sym", "place_label(path)", "block_selves"),
    fault("a Hash keyed by steps in words, holding Data, is refused", "known_hashes",
          "return true if VALUE_KEYS.any? { |kind| key.instance_of?(kind) } || CoreEffects.words?(key)",
          "return true if VALUE_KEYS.any? { |kind| key.instance_of?(kind) }", "known_hashes"),
    fault("a class given to all? of setup data in words is refused", "core_effects",
          "return true if ARRAY_PATTERN_QUESTIONS.include?(name) && words?(receiver) && arguments.one? && rubys_class?(arguments.first)",
          "return true if false", "array_walks"),
    fault("a drawn Array's pool a routine declares is in no scene", "per_frame_verbs",
          "scene_setup.nil? || scene_setup.equal?(@scene_setup) ? yield : recording_scene_setup(scene_setup) { yield }", "yield",
          "drawn_arrays"),
    # A plain number a save record keeps, and a local of the pass.
    fault("a plain number per-frame code keeps is read as a place of setup", "kept_places",
          " || locations.any? { |each| each.path == WALK_FILE }", "", "builder/save_data_plain_numbers"),
    fault("keep's place is read in a method the line calls after it", "kept_places",
          " && caller_frame_event?(point, site.scopes.first)", "", "builder/save_data_plain_numbers"),
    fault("a `*` past the first is taken to hand over one value", "kept_places",
          "count - written.size + 1 : walk.kept_splat_size(node)", "count - written.size + 1 : 1", "builder/save_data_plain_numbers"),
    fault("a reader is taken to read a field without its @", "kept_places",
          "kept_field(node, receiver, :\"@\#{method.original_name}\")", "kept_field(node, receiver, method.original_name)",
          "builder/save_data_plain_numbers"),
    fault("a method of one line is no place", "kept_places",
          "        kept_in_method(node, receiver, method) if game_source?(method)\n", "        nil\n", "builder/save_data_plain_numbers"),
    fault("a save record keeps the place's start, not the place", "places",
          "        return write_field(target.object, target.name, target.place) if target.object\n",
          "        return Kinds::Variable.started(@builder, target.name, Places.field_start(target.object, target.name), target.place) if target.object\n",
          "builder/save_data_plain_numbers"),
    fault("a local of the pass is state a save must keep", "kinds",
          ".tap { |made| made.note_set_each_pass unless lasting }.write(value, place)",
          ".write(value, place)", "builder/saves_keep_everything"),
    fault("a name the game block gives bare is no chosen name", "places",
          "return @builder.game_variable_marks.given_name(name) if object.is_a?(Builder)",
          "return @builder.game_variable_marks.chosen_name(name) if object.is_a?(Builder)", "chosen_names"),
    fault("a number a narrow variable cannot hold is taken as what it holds", "../ir/known_sizes",
          "known.variables[name] = range if range && fits?(range, @context.variable_slots[name])",
          "known.variables[name] = range if range", "sizes_of_kept_widths"),
    fault("a number an unsigned half cannot hold is taken as what the item holds", "../ir/known_sizes",
          "if range && fits?(range, @context.list_slots[list])", "if range", "sizes_of_kept_widths"),
    fault("the run ranges take an unsigned half for a whole word", "../ir/backends/number_ranges",
          "          return UNSIGNED_HALF if @masked_lists.include?(name)\n\n", "", "sizes_of_kept_widths"),
    fault("a divide check the lines above rule out is kept", "../ir/known_sizes",
          "@context.prove.call { truth_of(cond, known) == false }",
          "@context.prove.call { guard?(statement) && truth_of(cond, known) == false }",
          "ir/guardrails/ir_guardrail_stop_from_power_on"),
    fault("a number set before a loop that writes its local is dropped", "places",
          "          final = binding.local_variable_get(key.name)\n",
          "          final = binding.local_variable_get(key.name)\n          next unless final.is_a?(Integer)\n",
          "setup_numbers_stored_ahead"),
    fault("a number a called routine read is dropped by a later console value", "setup_writes",
          "start = before || numbers_set_in_setup(name)&.last&.value || 0", "start = 0",
          "setup_numbers_stored_ahead"),
    fault("a local given a variable's number starts at 0, whatever numbers its lines gave it", "setup_writes",
          "before || numbers_set_in_setup(name)&.last&.value || 0", "before || 0", "dsl/plain_ruby_answers_setup_waits"),
    fault("a later copy of a variable shares it in place of the number a routine read", "setup_writes",
          "return unless before || worked_out", "return unless worked_out", "setup_numbers_stored_ahead"),
    fault("a setup wait is no call of its frame blocks", "setup_writes",
          "        note_written_at_wait(node, mark)\n", "", "dsl/plain_ruby_answers_setup_waits"),
    fault("a field a frame block only sets is not compared at a setup wait", "methods",
          "        @builder.note_routine_use(:ivar, name, place(node), of: object, node: node)\n        note_handle",
          "        note_handle", "dsl/plain_ruby_answers_setup_waits"),
    fault("every field of an object a frame block reads is compared at a setup wait", "setup_wait_reads",
          "        return if path.nil? || @ruby_compiler_places.frame_wholes.include?(path)\n",
          "        return if true\n", "dsl/plain_ruby_answers_setup_waits"),
    fault("the game block's mark saved: false is read from its class", "places",
          "        return @builder.game_variable_marks.unsaved?(name) if object.is_a?(Builder)\n", "", "chosen_names")
  ].freeze

  module_function

  def run(chosen)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    left = Thread::Queue.new(chosen).close
    results = Dir.mktmpdir("compiler_faults") do |folder|
      workers = Array.new([Etc.nprocessors / 2, chosen.size].min) do |at|
        Thread.new { tried_in(copy_into(File.join(folder, at.to_s)), left) }
      end
      workers.flat_map(&:value)
    end
    results.sort_by { |fault, _| chosen.index(fault) }.each { |fault, outcome| puts "#{outcome.ljust(10)} #{fault.file}: #{fault.words}" }
    missed = results.reject { |_, outcome| outcome == "caught" }
    puts "#{results.size - missed.size} of #{results.size} caught in #{(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round} s"
    missed.empty?
  end

  # A copy of what the tests need, to put faults in. The emulators are not changed, so they are linked to.
  def copy_into(folder)
    FileUtils.mkdir_p(folder)
    FileUtils.cp_r(%w[lib test bin Gemfile Gemfile.lock vblank.gemspec], folder)
    Dir.glob("{ruby-*-emulator,examples}").each { |each| File.symlink(File.expand_path(each), File.join(folder, each)) }
    folder
  end

  def tried_in(folder, left)
    tried = []
    while (fault = left.pop)
      tried << [fault, outcome_of(fault, folder)]
    end
    tried
  end

  # "caught", "MISSED", or "OUT OF DATE" where the compiler has no such line any more.
  def outcome_of(fault, folder)
    path = File.join(folder, fault.path)
    as_it_was = File.read(path)
    return "OUT OF DATE" unless as_it_was.scan(fault.from).one?

    File.binwrite(path, as_it_was.sub(fault.from) { fault.to })
    fault.test_files.any? { |file| fails?(file, folder) } ? "caught" : "MISSED"
  ensure
    File.binwrite(path, as_it_was)
  end

  # The test runs going on now, each the group of processes it started in, so the tool can end them however it stops.
  RUNNING = Set.new
  RUNNING_LOCK = Mutex.new

  def fails?(file, folder)
    log = File.join(folder, "log")
    # Ruby's plain runner: a fault may break what the Ractors share. A group of its own, so ending it ends whatever
    # `bundle exec` started too.
    pid = Process.spawn({ "BUNDLE_GEMFILE" => File.join(folder, "Gemfile"), "RUBYOPT" => nil }, "bundle", "exec", "ruby", "-W0", "-Itest", file, "--no-ractor",
                        chdir: folder, out: log, err: log, pgroup: true)
    RUNNING_LOCK.synchronize { RUNNING << pid }
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + LIMIT
    until Process.wait(pid, Process::WNOHANG)
      return end_process(pid) if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep 0.05
    end
    RUNNING_LOCK.synchronize { RUNNING.delete(pid) }
    # A copy that does not load is no fault that a test caught.
    abort "#{file} did not run:\n#{File.read(log)}" unless File.read(log).match?(/^\d+ runs, /)
    !$CHILD_STATUS.success?
  end

  # Ends the test run +pid+ started, and every process in its group: a fault that loops never ends on its own.
  def end_process(pid)
    Process.kill(:KILL, -pid)
    Process.wait(pid)
    RUNNING_LOCK.synchronize { RUNNING.delete(pid) }
    true
  end

  # Ends every test run still going, as the tool stops for any reason, so none is left behind looping.
  def end_running
    RUNNING_LOCK.synchronize { RUNNING.to_a }.each do |pid|
      Process.kill(:KILL, -pid)
    rescue Errno::ESRCH
      # The group had ended already.
      nil
    end
  end
end

if $PROGRAM_NAME == __FILE__
  require "English"

  Dir.chdir(File.expand_path("..", __dir__))
  at_exit { CompilerFaults.end_running }
  %w[INT TERM HUP].each { |signal| trap(signal) { exit 1 } }
  chosen = CompilerFaults::FAULTS.select { |fault| ARGV.empty? || ARGV.any? { |word| "#{fault.file} #{fault.words}".include?(word) } }
  exit CompilerFaults.run(chosen)
end
