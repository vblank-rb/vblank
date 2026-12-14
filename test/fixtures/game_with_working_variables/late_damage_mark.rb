# frozen_string_literal: true

# LateScreenFlash reopened once @damage has its first number, to mark it unsaved. For
# test/all/vblank/builder/test_saves_keep_everything_reopened_class.rb.
class LateScreenFlash
  game_variables :damage, saved: false
end
