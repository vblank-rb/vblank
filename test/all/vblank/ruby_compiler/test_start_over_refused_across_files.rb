# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "tmpdir"
require "fileutils"

# An object that puts itself in a place in its own `initialize`, written in one file, while a second
# file fills the same place when it is empty. The scene that asks the second file for the object
# gets the one already there, so Ruby does not make a new one when the scene is made again.
#
# Written to files outside the tests' folder, as the constant memo in the kept-outside test is.
SELF_REG_FOLDER = Dir.mktmpdir("self_registration_files")
SELF_REG_OWNER = Process.pid
Minitest.after_run { FileUtils.rm_rf(SELF_REG_FOLDER) if Process.pid == SELF_REG_OWNER }

File.write(File.join(SELF_REG_FOLDER, "classes.rb"), <<~RUBY)
  class SelfRegGlobal
    attr_accessor :n

    def initialize
      @n = 0
      $self_reg_global = self
    end
  end

  class SelfRegCvar
    attr_accessor :n

    def initialize
      @n = 0
      @@current = self
    end
  end

  class SelfRegIndex
    @table = {}

    class << self
      attr_reader :table
    end

    attr_accessor :n

    def initialize
      @n = 0
      SelfRegIndex.table[:boss] = self
    end
  end

  class SelfRegTest
    @table = {}

    class << self
      attr_reader :table
    end

    attr_accessor :n

    def initialize
      @n = 0
      SelfRegTest.table[:boss] = self
    end
  end
RUBY

File.write(File.join(SELF_REG_FOLDER, "memos.rb"), <<~RUBY)
  module SelfRegGlobalMemo
    def self.current = $self_reg_global ||= SelfRegGlobal.new
  end

  class SelfRegCvar
    def self.current = @@current ||= new
    def self.forget = @@current = nil
  end

  module SelfRegIndexMemo
    def self.current = SelfRegIndex.table[:boss] ||= SelfRegIndex.new
  end

  module SelfRegTestMemo
    def self.current
      SelfRegTest.table[:boss] = SelfRegTest.new unless SelfRegTest.table[:boss]
      SelfRegTest.table[:boss]
    end
  end
RUBY

load File.join(SELF_REG_FOLDER, "classes.rb")
load File.join(SELF_REG_FOLDER, "memos.rb")

class SceneSelfRegGlobal < VBlank::Scene
  def initialize = @held = SelfRegGlobalMemo.current
  def update = @held.n += 1
  def value = @held.n
end

class SceneSelfRegCvar < VBlank::Scene
  def initialize = @held = SelfRegCvar.current
  def update = @held.n += 1
  def value = @held.n
end

class SceneSelfRegIndex < VBlank::Scene
  def initialize = @held = SelfRegIndexMemo.current
  def update = @held.n += 1
  def value = @held.n
end

class SceneSelfRegTest < VBlank::Scene
  def initialize = @held = SelfRegTestMemo.current
  def update = @held.n += 1
  def value = @held.n
end

# Where a class puts `self` in one file and another file fills the same place only when it is
# empty, Ruby hands back the object already there when the scene is made again (4 here), and
# `start_over` would put it back as `initialize` left it (0). The build cannot read every file,
# so it refuses an object a place outside the scene holds, once the game changes its fields,
# whether or not its class stores `self` there.
class TestStartOverRefusedAcrossFiles < Minitest::Test
  include RubyAnswers

  runs_on_the_main_ractor!

  GLOBAL_GAME = proc do
    $self_reg_global = nil
    k = m = 0
    part :play
    owner = scene SceneSelfRegGlobal
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  CVAR_GAME = proc do
    SelfRegCvar.forget
    k = m = 0
    part :play
    owner = scene SceneSelfRegCvar
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  INDEX_GAME = proc do
    SelfRegIndex.table.clear
    k = m = 0
    part :play
    owner = scene SceneSelfRegIndex
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  TEST_GAME = proc do
    SelfRegTest.table.clear
    k = m = 0
    part :play
    owner = scene SceneSelfRegTest
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  def test_global_filled_by_a_second_file_is_refused_naming_the_place
    assert_equal 4, ruby_answers(4, %i[m], &GLOBAL_GAME).fetch(:m)
    refused("global", /of an object kept in `\$self_reg_global`/, on: :compiled, &GLOBAL_GAME)
  end

  def test_class_variable_filled_by_a_second_file_is_refused_naming_the_place
    assert_equal 4, ruby_answers(4, %i[m], &CVAR_GAME).fetch(:m)
    refused("class_variable", /of an object kept in `SelfRegCvar`'s `@@current`/, on: :compiled, &CVAR_GAME)
  end

  def test_index_filled_by_a_second_file_is_refused_naming_the_place
    assert_equal 4, ruby_answers(4, %i[m], &INDEX_GAME).fetch(:m)
    refused("index", /of an object kept in `SelfRegIndex`'s `@table`/, on: :compiled, &INDEX_GAME)
  end

  def test_index_set_under_unless_filled_by_a_second_file_is_refused_naming_the_place
    assert_equal 4, ruby_answers(4, %i[m], &TEST_GAME).fetch(:m)
    refused("index_set_under_unless", /of an object kept in `SelfRegTest`'s `@table`/, on: :compiled, &TEST_GAME)
  end
end
