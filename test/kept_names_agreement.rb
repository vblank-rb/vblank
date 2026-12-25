# frozen_string_literal: true

require "fileutils"

# What a test reads by name (`game[:score]`, VBlank::Playthroughs::KeptReader), held to what plain
# Ruby holds there: every local and `@` variable of a case's game block (RubyAnswers#agrees), as
# each pass ends, all the way down, read from a play as an author's test makes one. A name that is
# refused is no wrong answer. It is written to a file for each test process, and counted as the
# run ends. One the game keeps no value for is a wrong answer where Ruby changes it as the game
# plays (#changes_in_play?).
module KeptNamesAgreement
  REFUSALS_FOLDER = File.join("build", "test", "unread_names")

  # How a refusal of a name the game keeps no value for starts.
  NO_VALUE_REFUSAL = "The game keeps no value named"

  # A collection or an object as Ruby holds it at one moment: its +kind+, what it holds by index,
  # key, member or instance variable, and the number of the Ruby object itself.
  Held = Struct.new(:kind, :items, :holder)

  # The names of the locals the game block +game+ declares, and of the `@` variables its own code
  # names: not those in a class or a method it writes, which are another object's.
  def self.block_names(game)
    block = VBlank::RubyCompiler::Source.tree_of(game).node
    fields = []
    queue = [block]
    until queue.empty?
      node = queue.shift
      case node
      when Prism::ClassNode, Prism::ModuleNode, Prism::DefNode then next
      end
      fields << node.name if node.type.start_with?("instance_variable") && node.respond_to?(:name)
      queue.concat(node.compact_child_nodes)
    end
    block.locals + fields.uniq
  end

  # +value+ as it is now, whatever a later pass changes in it. A value can hold itself, so each is
  # copied once. The stage stands for the game itself (a case's `self`), which a test reads no
  # state of.
  def self.form(value, made = {}.compare_by_identity)
    case value
    when Numeric, Symbol, NilClass, TrueClass, FalseClass then value
    when String then value.dup
    when Module, Proc, Method, Range, RubyAnswers::Stage then :no_value
    else made[value] || held_form(value, made)
    end
  end

  def self.held_form(value, made)
    case value
    when Array then filled(made, value, :array, value.each_with_index.map { |item, index| [index, item] })
    when Hash then filled(made, value, :hash, value.to_a)
    when Struct, Data then filled(made, value, :struct, value.to_h.to_a)
    when Object
      # rubocop:disable VBlank/ReachAround -- following whatever an object of a case holds
      filled(made, value, :object, value.instance_variables.map { |name| [name, value.instance_variable_get(name)] })
      # rubocop:enable VBlank/ReachAround
    else :no_value
    end
  end

  def self.filled(made, value, kind, pairs)
    held = made[value] = Held.new(kind, {}, value.__id__)
    pairs.each { |key, item| held.items[key] = form(item, made) }
    held
  end

  # Where what +reader+ reads differs from Ruby as the pass +at+ ends, in words. +forms+ holds the
  # forms of the game block's names as setup ends and then as each pass ends. A refused name is
  # put in +refusals+.
  def self.differences(reader, forms, at, refusals)
    found = []
    forms.fetch(at + 1).each do |name, form|
      next if form == :no_value

      queue = [[name.to_s, forms.map { |each| each[name] }, -> { reader[name] }]]
      met = {}
      until queue.empty?
        path, history, read = queue.shift
        expected = history.fetch(at + 1)
        begin
          got = read.call
        rescue VBlank::Playthroughs::Unreadable => e
          if e.message.start_with?(NO_VALUE_REFUSAL) && changes_in_play?(history)
            found << "game[...] #{path}: Ruby changes it, and the game keeps no value for it"
          else
            refusals << "#{path}: #{e.message}"
          end
          next
        rescue StandardError => e
          found << "game[...] #{path}: raised #{e.class}: #{e.message}"
          next
        end
        next if expected == :no_value
        next found << "game[...] #{path}: Ruby #{shown(expected)}, the game #{got.inspect}" unless same_shape?(expected, got)
        next unless expected.is_a?(Held) && !met[[expected.__id__, got.__id__]]

        met[[expected.__id__, got.__id__]] = true
        items_of(history, at, got).each { |step, past, reading| queue << ["#{path}#{step}", past, reading] }
      end
    end
    found
  end

  # Is +got+ what +expected+ is, without what either holds?
  def self.same_shape?(expected, got)
    kept = VBlank::Playthroughs::KeptState === got
    return !kept && expected == got unless expected.is_a?(Held)

    case expected.kind
    when :array then !kept && got.is_a?(Array) && got.size == expected.items.size
    when :hash then kept || (got.is_a?(Hash) && got.keys.sort_by(&:inspect) == expected.items.keys.sort_by(&:inspect))
    else kept || got.is_a?(Struct)
    end
  end

  # What +got+ holds beside what Ruby holds there, +history+ being Ruby's value as setup ends and
  # as each pass ends: each step, Ruby's values at it, and the read.
  def self.items_of(history, at, got)
    expected = history.fetch(at + 1)
    if VBlank::Playthroughs::KeptState === got
      # An object's fields that never change are not kept, so those the copy has are compared, and
      # those it lacks that Ruby changes.
      lacked = (expected.items.keys - got.kept_fields.keys).select do |name|
        expected.items[name] != :no_value && field_changes?(history, expected.holder, name)
      end
      return (got.kept_fields.keys + lacked).map { |name| [".#{name}", values_at(history, name), -> { got[name] }] }
    end

    step = ->(key) { %i[array hash].include?(expected.kind) ? "[#{key.inspect}]" : ".#{key}" }
    expected.items.keys.map { |key| [step.call(key), values_at(history, key), -> { got[key] }] }
  end

  # What each value of +history+ holds at +key+. An instance variable Ruby has not set yet reads
  # as nil.
  def self.values_at(history, key)
    unset = key.to_s.start_with?("@") ? nil : :not_in_ruby
    history.map { |each| each.is_a?(Held) ? each.items.fetch(key, unset) : :not_held }
  end

  # Is any value of +history+ another than the first?
  def self.changes?(history) = history.any? { |each| each != history.first }

  # Does Ruby change +values+, one for each moment, as the game plays? A value the first pass makes
  # where there was none, as `@x ||= ...` does, is not counted: the game works it out as it
  # builds, and holds it for good. One made in a later pass is counted.
  def self.changes_in_play?(values)
    values.each_cons(2).with_index.any? { |(before, after), at| changed?(before, after, first_pass: at.zero?) }
  end

  # Does Ruby change the field +name+ of the object +holder+, at the moments +history+ holds it, as
  # the game plays? Another object held there is not looked at: its field is no change to this one.
  def self.field_changes?(history, holder, name)
    moments = history.each_with_index.select { |each, _| each.is_a?(Held) && each.holder == holder }
    moments.each_cons(2).any? do |(before, _), (after, at)|
      changed?(before.items.fetch(name, nil), after.items.fetch(name, nil), first_pass: at == 1)
    end
  end

  # Is +after+ another value than +before+, all the way down (#changes_in_play?)?
  def self.changed?(before, after, first_pass:)
    queue = [[before, after]]
    met = {}.compare_by_identity
    until queue.empty?
      was, now = queue.shift
      next if was == :not_held || (was.nil? && first_pass)

      unless was.is_a?(Held) && now.is_a?(Held) && was.kind == now.kind && was.holder == now.holder
        return true unless was == now || (not_a_number?(was) && not_a_number?(now))

        next
      end
      next if met[was]

      met[was] = true
      # An Array that grows is changed. A Hash given a key or an object given a variable is made.
      keys = was.kind == :array ? was.items.keys | now.items.keys : was.items.keys
      keys.each { |key| queue << [was.items.fetch(key, :not_there), now.items.fetch(key, :not_there)] }
    end
    false
  end

  # NaN is equal to nothing, itself included, though it has not changed.
  def self.not_a_number?(value) = value.is_a?(Float) && value.nan?

  def self.shown(form)
    return form.inspect unless form.is_a?(Held)

    form.kind == :array ? "an Array of #{form.items.size}" : "#{form.kind == :hash ? 'a Hash' : 'an object'} of #{form.items.keys}"
  end

  # Writes down the names +name+, a case, had refused, each once, saying of which Ruby's value
  # changes in +forms+, the forms as setup ends and as each pass ends.
  def self.note_refusals(name, refusals, forms)
    return if refusals.empty?

    FileUtils.mkdir_p(REFUSALS_FOLDER)
    changed = forms.last.to_h.keys.select { |local| changes?(forms.map { |each| each[local] }) }.map(&:to_s)
    lines = refusals.uniq.map do |refusal|
      "#{name}: #{'(Ruby changes it) ' if changed.include?(refusal[/\A@?\w+/])}#{refusal}\n"
    end
    File.write(File.join(REFUSALS_FOLDER, "#{Process.pid}.txt"), lines.join, mode: "a")
  end

  def self.report_refusals
    file = File.join(REFUSALS_FOLDER, "#{Process.pid}.txt")
    puts "game[...] refused #{File.readlines(file).size} names of the answer cases: #{file}" if File.file?(file)
  end
end

Minitest.after_run { KeptNamesAgreement.report_refusals }
