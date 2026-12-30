# frozen_string_literal: true

require "prism"

# The parameter lists of the methods in a Ruby source, for the check on positional arguments
# (tools/lint.rb). RuboCop's Metrics/ParameterLists gives a count and a place, and its count takes
# in `*rest` and `**options` and sees blocks. What counts here is read from the source itself.
module ParameterLists
  # One method's parameter list. +line+ and +column+ are where it begins, numbered from 1 as RuboCop
  # numbers them. +signature+ is the method's name and parameters on one line, with no comment among
  # them, to compare two versions of the source by.
  ParameterList = Data.define(:method_name, :line, :column, :positional_count, :signature, :data_initialize)

  # Every `def` with parameters in `source`. A block's parameters are not a method's.
  def self.in_source(source)
    finder = Finder.new
    Prism.parse(source).value.accept(finder)
    finder.lists
  end

  # Walks a parsed source, noting whether it is inside the block of a `Data.define` or `Struct.new`.
  class Finder < Prism::Visitor
    VALUE_CLASS_MAKERS = { "Data" => :define, "Struct" => :new }.freeze

    attr_reader :lists

    def initialize
      super
      @lists = []
      @in_value_class_block = false
    end

    def visit_call_node(node)
      maker = node.receiver && VALUE_CLASS_MAKERS[node.receiver.slice.delete_prefix("::")]
      return super unless node.block && maker == node.name

      within_value_class_block(true) { super }
    end

    def visit_class_node(node)
      within_value_class_block(false) { super }
    end

    def visit_module_node(node)
      within_value_class_block(false) { super }
    end

    def visit_def_node(node)
      add_list(node) if node.parameters
      within_value_class_block(false) { super }
    end

    private

    # Each parameter's own text, so that no comment between two of them comes with it.
    def each_parameter(list)
      all = [*list.requireds, *list.optionals, list.rest, *list.posts, *list.keywords, list.keyword_rest, list.block]
      all.compact.map { |parameter| parameter.slice.gsub(/\s+/, " ") }.join(", ")
    end

    def within_value_class_block(inside)
      outer = @in_value_class_block
      @in_value_class_block = inside
      yield
      @in_value_class_block = outer
    end

    def add_list(node)
      parameters = node.parameters
      start = node.lparen_loc || parameters.location
      receiver = node.receiver && "#{node.receiver.slice}."
      @lists << ParameterList.new(
        method_name: node.name.to_s,
        line: start.start_line,
        column: start.start_character_column + 1,
        positional_count: parameters.requireds.size + parameters.optionals.size + parameters.posts.size,
        signature: "#{receiver}#{node.name}(#{each_parameter(parameters)})",
        data_initialize: @in_value_class_block && node.name == :initialize,
      )
    end
  end
end
