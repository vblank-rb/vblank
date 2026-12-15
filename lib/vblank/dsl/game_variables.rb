# frozen_string_literal: true

module VBlank
  module DSL
    # What a `game_variables` line names and marks of a part's instance variables, or the game block's:
    # the names it gives their game variables (`game_variables states: :lit_state`), and which a
    # save never keeps (`saved: false`). Both front ends read the line: today's rewrite
    # (PlainRuby::InstanceVariables), which also takes a bare name to mean the instance variable
    # is the game's, and the plain Ruby compiler (RubyCompiler::Places), which finds that from
    # what per-frame code writes and reads the line for the names and the marks alone.
    #
    # A class keeps what its lines name and mark in constants of its own, which every Ractor that builds a
    # game can read; the game block's lines are kept by its builder (BlockMarks).
    module GameVariables # :nodoc:
      # The constant a class keeps the instance variables it names in, as `:@busy`.
      NAMES_CONSTANT = :VBLANK_GAME_VARIABLES

      # The constant a class keeps the variable names it chose in, as `{ :@states => :lit_state }`.
      CHOSEN_NAMES_CONSTANT = :VBLANK_GAME_VARIABLE_NAMES

      # The constant a class keeps the instance variables it marks `saved: false` in, as `:@busy`.
      UNSAVED_NAMES_CONSTANT = :VBLANK_UNSAVED_GAME_VARIABLES

      # What the game block's own `game_variables` lines name and mark, kept by its builder
      # (Builder#game_variable_marks): the instance variables they name, those marked
      # `saved: false`, and the names chosen for some, each by its label (`:@hits`).
      class BlockMarks
        def initialize
          @named = Set.new
          @unsaved = Set.new
          @chosen = {}
        end

        # One line's +labels+, with +chosen+ names for some, and the +unsaved+ among them.
        def note_line(labels, chosen, unsaved:)
          @named.merge(labels)
          @unsaved.merge(unsaved)
          @chosen = GameVariables.merge_chosen_names(@chosen, chosen)
        end

        def named?(label) = @named.include?(label)
        def unsaved?(label) = @unsaved.include?(label)
        def chosen_name(label) = @chosen[label]

        # The variable name the lines give +label+: the one chosen for it, or, for one named bare
        # (`game_variables :hearts`), the instance variable's own (`hearts`), which today's front end
        # gives it too. Nil for one no line names.
        def given_name(label)
          return @chosen[label] if @chosen.key?(label)

          @named.include?(label) ? label.to_s.delete_prefix("@").to_sym : nil
        end
      end

      module_function

      # `game_variables :busy, :seed`, written in a class's body, a module's, or the game block
      # (+owner+ is whichever ran it). A Hash among +names+, or the keywords left in +chosen+
      # (`game_variables states: :lit_state`), names an instance variable and gives its game
      # variable a name of the game's own, which a profile and a test read it by.
      #
      # `saved: false` marks every instance variable on the line as scratch: a save record
      # never keeps one, and `saves_keep_everything` passes it over. That is what a name starting
      # with _ says for a `var`, without making the game write a second name for each.
      #
      # On today's front end the mark must come before the variable's first number, since that
      # line makes the variable: a mark after it is refused (PlainRuby::InstanceVariables::Uses#refuse_late_unsaved_mark!).
      def name_game_variables(owner, *names, saved: true, **chosen_by_keyword)
        refuse_saved_not_true_or_false!(saved)
        names += [chosen_by_keyword] unless chosen_by_keyword.empty?
        labels, chosen = labels_and_chosen_names(names)
        refuse_naming_nothing!(saved) if labels.empty?
        uses = owner.is_a?(Builder) ? owner.instance_variable_uses : Builder::Session.builder&.instance_variable_uses
        uses&.refuse_late_unsaved_mark!(owner, labels) unless saved
        case owner
        when Builder then owner.game_variable_marks.note_line(labels, chosen, unsaved: saved ? [] : labels)
        when Module
          name_in_module(owner, labels)
          name_in_module(owner, labels, constant: UNSAVED_NAMES_CONSTANT) unless saved
          store_chosen_names(owner, chosen) unless chosen.empty?
          # A class reopened while a game builds: the build's cache of class names is out of date.
          uses&.clear_class_name_cache
        else refuse_named_outside_class!(owner)
        end
        nil
      end

      def refuse_naming_nothing!(saved)
        if saved
          raise DSL::Refused, "`game_variables` names no instance variable, so it does nothing. To fix this, name " \
                                    "the variables on the same line, like `game_variables :busy`, or delete the line." \
                                    "#{Messages::AuthorSource.at_author_line}"
        end

        raise DSL::Refused, "`game_variables saved: false` names no instance variable, so it marks nothing. To fix " \
                                  "this, name the variables on the same line, like `game_variables :busy, saved: false`." \
                                  "#{Messages::AuthorSource.at_author_line}"
      end

      # +names+ as instance variable labels, and the names the game chose for some of them.
      def labels_and_chosen_names(names)
        labels = []
        chosen = {}
        names.each do |name|
          next labels << instance_variable_label(name) unless name.is_a?(Hash)

          name.each do |instance_variable, variable_name|
            label = instance_variable_label(instance_variable)
            labels << label
            chosen[label] = chosen_variable_name!(label, variable_name)
          end
        end
        [labels, chosen]
      end

      def refuse_saved_not_true_or_false!(saved)
        return if [true, false].include?(saved)

        raise DSL::Refused, "`game_variables` takes `saved: false` or `saved: true`, and it was given " \
                                  "`saved: #{saved.inspect}`. If a save never keeps these variables, write `saved: " \
                                  "false`. To give `@saved` a name of its own, write `game_variables({ saved: " \
                                  "#{saved.inspect} })`.#{Messages::AuthorSource.at_author_line}"
      end

      # The name +label+'s game variable is given, `:lit_state` from `states: :lit_state`, refused
      # unless it is a word a variable can be named.
      def chosen_variable_name!(label, variable_name)
        word = variable_name.to_s if variable_name.is_a?(Symbol) || variable_name.is_a?(String)
        return word.to_sym if word&.match?(/\A[a-z_][a-z0-9_]*\z/)

        raise DSL::Refused, "`game_variables` gives `#{label}` the variable name #{variable_name.inspect}. A variable " \
                                  "name is a word of small letters, digits and `_`. To fix this, give a name like " \
                                  "`#{label.to_s.delete_prefix('@')}: :lit_state`." \
                                  "#{Messages::AuthorSource.at_author_line}"
      end

      # The names a class chose, kept as its names are (#name_in_module).
      def store_chosen_names(owner, chosen)
        named = owner.const_defined?(CHOSEN_NAMES_CONSTANT, false) ? owner.const_get(CHOSEN_NAMES_CONSTANT, false) : {}
        merged = merge_chosen_names(named, chosen)
        return if merged == named

        owner.class_eval { remove_const(CHOSEN_NAMES_CONSTANT) } if owner.const_defined?(CHOSEN_NAMES_CONSTANT, false)
        owner.const_set(CHOSEN_NAMES_CONSTANT, Ractor.make_shareable(merged))
      end

      # +named+ with +chosen+ added. An instance variable keeps one name, and two of them never
      # share one: each would find the other's variable taken.
      def merge_chosen_names(named, chosen)
        merged = named.merge(chosen) do |label, before, now|
          refuse_two_names!(label, before, now) unless before == now
          now
        end
        refuse_shared_names!(merged)
        merged
      end

      def refuse_two_names!(label, before, now)
        raise DSL::Refused, "`game_variables` gives `#{label}` the variable name :#{now}, and an earlier line gave it " \
                                  ":#{before}. To fix this, give it one name.#{Messages::AuthorSource.at_author_line}"
      end

      def refuse_shared_names!(chosen)
        chosen.group_by { |_, name| name }.each do |name, pairs|
          next if pairs.length < 2

          raise DSL::Refused, "`game_variables` gives #{pairs.map { |label, _| "`#{label}`" }.join(' and ')} the same " \
                                    "variable name, :#{name}. To fix this, give each one a name of its own." \
                                    "#{Messages::AuthorSource.at_author_line}"
        end
      end

      # The names +holder+ and the classes and modules it is made from chose. Where two chose for
      # one instance variable, the nearest wins: a subclass can name its parent's again.
      def chosen_names_of(holder)
        holder.ancestors.reverse.each_with_object({}) do |each_module, chosen|
          chosen.merge!(each_module.const_get(CHOSEN_NAMES_CONSTANT, false)) if each_module.const_defined?(CHOSEN_NAMES_CONSTANT, false)
        end
      end

      # The instance variables +holder+ and the classes and modules it is made from mark `saved: false`.
      def unsaved_names_of(holder) = names_in_module(holder, constant: UNSAVED_NAMES_CONSTANT)

      def refuse_chosen_name_taken!(label, name)
        raise DSL::Refused, "`game_variables` gives `#{label}` the variable name :#{name}, and another variable of the " \
                                  "game has that name. To fix this, give `#{label}` a name that no other variable has." \
                                  "#{Messages::AuthorSource.at_author_line}"
      end

      # `:busy` as `:@busy`.
      def instance_variable_label(name)
        unless name.is_a?(Symbol) || name.is_a?(String)
          raise DSL::Refused, "`game_variables` takes the names of instance variables, like `game_variables :busy`. " \
                                    "It was given #{name.inspect}.#{Messages::AuthorSource.at_author_line}"
        end

        :"@#{name.to_s.delete_prefix('@')}"
      end

      # A class keeps its names in a constant, which every Ractor that builds a game can read. A
      # second line, in the body or in the class reopened, adds its names, as a second
      # `attr_reader` does; the same line run again (a file loaded twice) changes nothing.
      # The marks `saved: false` sets are kept the same way, in a constant of their own.
      def name_in_module(owner, labels, constant: NAMES_CONSTANT)
        if owner.const_defined?(constant, false)
          named = owner.const_get(constant, false)
          labels = named | labels
          return if labels == named

          owner.class_eval { remove_const(constant) }
        end

        owner.const_set(constant, Ractor.make_shareable(labels.uniq))
      end

      # The instance variables +holder+ and the classes and modules it is made from name (or, given
      # UNSAVED_NAMES_CONSTANT, mark `saved: false`).
      def names_in_module(holder, constant: NAMES_CONSTANT)
        holder.ancestors.flat_map do |each_module|
          each_module.const_defined?(constant, false) ? each_module.const_get(constant, false) : []
        end
      end

      # +held+ in words: a String as it is written, any other object as "a Kind".
      def object_words(held)
        return held.inspect if held.is_a?(String)

        kind = held.class.name.split("::").last
        "#{kind.match?(/\A[AEIOU]/) ? 'an' : 'a'} #{kind}"
      end

      def refuse_named_outside_class!(owner)
        raise DSL::Refused, "`game_variables` names the instance variables of a class, so it goes in the class's body. " \
                                  "Here it is called on #{object_words(owner)}. To fix this, move it to " \
                                  "the line after `class`.#{Messages::AuthorSource.at_author_line}"
      end
    end
  end
end

# `game_variables` in a class body. Today's front end rewrites it into a call to GameVariables in
# every file it reads as game code, so there the method is only reached from a file that came in
# some other way: without it that file stops with a NoMethodError naming no fix, and this names the
# fix instead. The compiler reads a file however it came in, and takes the names from the class
# (RubyCompiler::Places).
class Module
  private def game_variables(*names, **settings)
    at = caller_locations(1, 1).first
    VBlank::DSL::PlainRuby::InstanceVariables.refuse_unread_file!(at) unless VBlank.game_file_compiled?(at.path)
    VBlank::DSL::GameVariables.name_game_variables(self, *names, **settings)
  end
end
