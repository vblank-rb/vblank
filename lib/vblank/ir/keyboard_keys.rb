# frozen_string_literal: true

# Written by tools/make_dos_keys.rb from the DOS core's key map. Do not edit it.

module VBlank
  module IR
    module Buttons
      # A PC keyboard's keys, one name for each: the same names in a test, a film and a tape.
      # The list is written from the DOS emulator's key table (RubyDOSEmulator::Keyboard::KEYS)
      # and is only a source of names here: a build holds them without the emulator.
      KEYBOARD_NAMES = %i[
      key_backspace key_tab key_enter key_pause key_escape key_space
      key_quote key_comma key_minus key_period key_slash key_0
      key_1 key_2 key_3 key_4 key_5 key_6
      key_7 key_8 key_9 key_semicolon key_equals key_left_bracket
      key_backslash key_right_bracket key_backquote key_a key_b key_c
      key_d key_e key_f key_g key_h key_i
      key_j key_k key_l key_m key_n key_o
      key_p key_q key_r key_s key_t key_u
      key_v key_w key_x key_y key_z key_delete
      key_kp_0 key_kp_1 key_kp_2 key_kp_3 key_kp_4 key_kp_5
      key_kp_6 key_kp_7 key_kp_8 key_kp_9 key_kp_period key_kp_divide
      key_kp_multiply key_kp_minus key_kp_plus key_kp_enter key_up key_down
      key_right key_left key_insert key_home key_end key_page_up
      key_page_down key_f1 key_f2 key_f3 key_f4 key_f5
      key_f6 key_f7 key_f8 key_f9 key_f10 key_f11
      key_f12 key_num_lock key_caps_lock key_scroll_lock key_right_shift key_left_shift
      key_right_ctrl key_left_ctrl key_right_alt key_left_alt key_print_screen
      ].freeze
    end
  end
end
