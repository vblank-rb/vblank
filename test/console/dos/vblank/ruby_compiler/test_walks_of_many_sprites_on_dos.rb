# frozen_string_literal: true

require "test_helper"
require "many_sprites_walk_tests"

# Eighty sprites walked as the game plays, on DOS
# (ManySpritesWalkTests in test/many_sprites_walk_tests.rb).
class TestWalksOfManySpritesOnDOS < Minitest::Test
  include ManySpritesWalkTests
end
