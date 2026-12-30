# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # The game's file on the memory card (Console::PS1Card says how a card keeps files), kept
          # the same as save memory by a task that runs beside the game.
          #
          # ### The task
          #
          # It is written as ordinary code with a stack of its own, and run a step at a time: at the
          # end of each pass the game switches to it (rt_card_resume), and each time it waits for a
          # frame of the card it switches back (rt_card_yield). So finding the file, making it and
          # writing to it read in order, and no frame of it costs the game more than the switch. At
          # power-on the same code runs straight through, the exchanges watched, and reads the file
          # into save memory.
          #
          # ### What it will not do
          #
          # The player's other saves are on the card too, so it writes only to the frames of its own
          # file and the directory frames that file needs, and it never formats a card. It reads the
          # card's directory again before it writes after a card may have changed: the first write
          # of a run, a card that stopped answering, a card that says it was just put in. A card it
          # cannot read, an unformatted one, one with a wrong directory checksum, one with no room
          # and one whose file of this name holds other bytes than this run wrote are left alone,
          # and the game plays on with its saves in memory, trying again in a second.
          #
          # ### Keeping what is on the card whole
          #
          # A file is made data first and directory last, so a card pulled out while it is made has
          # no broken file, only free blocks written over. It grows the same way: the new blocks and
          # their directory frames first, then the old last block pointed at them. Writes then
          # follow in the order the game made them (Saving).
          module CardFile
            # How the card stands, in STATE.
            UNBOUND = 0  # no card read yet, or one that stopped answering
            UNUSABLE = 1 # a card that can take no file of this game's
            EMPTY = 2    # a card with room, and no file of this name yet
            FOUND = 3    # a card holding the game's file, its blocks in BLOCKS

            RETRY_FRAMES = 60    # before a card that could not be used is read again
            REWRITE_FRAMES = 300 # before a save_var frame just written is written again, while nothing else waits
            # The frames of save_var's block (SaveLayout::START), which a game can change on every
            # pass.
            VAR_FRAMES = SaveLayout::START / Console::PS1Card::FRAME
            FRESH_FRAMES = 4     # how long after the directory was read a first write may follow it
            STACK_BYTES = 1024
            CONTEXT_BYTES = 40   # s0 to s7, sp and ra

            STATE = "rt card file state"
            BOUND_AT = "rt card read at"
            FAILED_AT = "rt card failed at"
            BLOCK_COUNT = "rt card file block count"
            BLOCKS = "rt card file blocks" # the file's blocks in order, a word each
            LAST_FRAME = "rt card frame written" # one past the frame of save memory written last
            LAST_AT = "rt card frame written at"
            FLUSHING = "rt card flushing"
            BOOTING = "rt card booting"
            GAME_CONTEXT = "rt card game context"
            TASK_CONTEXT = "rt card task context"

            MIRROR = "rt save memory on the card" # what the file is known to hold
            DIRECTORY = "rt card directory"       # the card's first sixteen frames, as read
            BUFFER = "rt card frame buffer"
            STACK = "rt card task stack"

            WORDS = [STATE, BOUND_AT, FAILED_AT, BLOCK_COUNT, LAST_FRAME, LAST_AT, FLUSHING, BOOTING].freeze

            PS1Card = Console::PS1Card
            FRAME = PS1Card::FRAME

            module_function

            # The file +program+, titled +title+, saves in, or nil for a program that saves nothing.
            def file_of(program, title:)
              return unless SaveLayout.named_by?(program)

              memory = SaveLayout.memory_of(program)
              declared = program.walk.find { |node| node.kind == :save_memory }
              halves = (declared&.records || []).map { |_name, half, copies| [half, copies] }
              PS1Card::SaveFile.new(name: PS1Card.name_for(title), title: title, bytes: memory.size,
                                        filled: memory.bytes_filled(halves))
            end

            def reserve(memory, bytes:)
              WORDS.each { |name| memory.reserve(name, 4) }
              memory.reserve(BLOCKS, (PS1Card::FILE_BLOCKS + 1) * 4)
              [GAME_CONTEXT, TASK_CONTEXT].each { |name| memory.reserve(name, CONTEXT_BYTES) }
              memory.reserve_top(MIRROR, bytes)
              memory.reserve_top(DIRECTORY, (PS1Card::FILE_BLOCKS + 1) * FRAME)
              memory.reserve_top(BUFFER, FRAME)
              memory.reserve_top(STACK, STACK_BYTES)
            end

            def emit(asm, memory, file)
              Parts.new(asm: asm, memory: memory, file: file).emit
            end

            # The writing of the routines, with what they are written for at hand.
            Parts = Data.define(:asm, :memory, :file) do
              def emit
                emit_boot
                emit_switch
                emit_task
                emit_bind
                emit_create
                emit_grow
                emit_write_data
                emit_entries
                emit_free_and_named
                emit_blocks_needed
                emit_small
                emit_constants
              end

              def at(name) = Runtime.at(memory, name)
              def frames = file.bytes / FRAME

              def get(register, name) = asm.lw(register, at(name), :gp)
              def put(register, name) = asm.sw(register, at(name), :gp)

              def set(name, number)
                asm.li(:t0, number)
                put(:t0, name)
              end

              # A routine at +label+ keeping +kept+ and the way back on the stack, left by a branch
              # to "#{label}_return".
              def routine(label, *kept)
                asm.label(label)
                size = 4 * (kept.size + 1)
                asm.addiu(:sp, :sp, -size)
                [:ra, *kept].each_with_index { |register, i| asm.sw(register, i * 4, :sp) }
                yield
                asm.label("#{label}_return")
                [:ra, *kept].each_with_index { |register, i| asm.lw(register, i * 4, :sp) }
                asm.jr(:ra) { asm.addiu(:sp, :sp, size) }
              end

              def return_from(label) = asm.b("#{label}_return")

              # Save memory on the card read into save memory before the game's first line, and the
              # task set to start.
              def emit_boot
                routine("rt_card_boot") do
                  [Saving::IMAGE, MIRROR].each do |name|
                    asm.li(:a0, memory[name])
                    asm.li(:a2, file.bytes)
                    asm.jal("rt_card_fill_fresh")
                  end
                  set(Card::POLLED, 1)
                  set(BOOTING, 1)
                  asm.jal("rt_card_bind")
                  put(:zero, Card::POLLED)
                  put(:zero, BOOTING)
                  asm.li(:t0, memory[STACK] + STACK_BYTES)
                  asm.sw(:t0, at(TASK_CONTEXT) + 32, :gp)
                  asm.la(:t0, "rt_card_task")
                  asm.sw(:t0, at(TASK_CONTEXT) + 36, :gp)
                end
              end

              def emit_switch
                asm.label("rt_card_resume")
                get(:t0, Card::STATUS)
                asm.li(:t1, Card::BUSY)
                asm.bne(:t0, :t1, "rt_card_resume_now")
                asm.jr(:ra) # still waiting for a frame of the card
                asm.label("rt_card_resume_now")
                emit_switch_from(GAME_CONTEXT, TASK_CONTEXT)
                asm.label("rt_card_yield")
                emit_switch_from(TASK_CONTEXT, GAME_CONTEXT)
              end

              def emit_switch_from(from, to)
                kept = %i[s0 s1 s2 s3 s4 s5 s6 s7 sp ra]
                kept.each_with_index { |register, i| asm.sw(register, at(from) + (i * 4), :gp) }
                kept.each_with_index { |register, i| asm.lw(register, at(to) + (i * 4), :gp) }
                asm.jr(:ra)
              end

              def emit_task
                asm.label("rt_card_task")
                get(:t0, Saving::COUNT)
                asm.beq(:t0, :zero, "rt_card_task_idle")
                # A frame of save_var's alone in the queue that was just written waits, as the
                # Advance waits before it writes flash again (Builder::SaveVarRecord): a number a
                # game changes on every pass would otherwise wear the card out, written sixty times
                # a second. A record is never made to wait, since a game writes one when it saves.
                asm.li(:t1, 1)
                asm.bne(:t0, :t1, "rt_card_task_busy")
                get(:t0, FLUSHING)
                asm.bne(:t0, :zero, "rt_card_task_busy")
                get(:a0, Saving::HEAD)
                asm.jal("rt_card_entry")
                asm.lw(:t0, 0, :v0)
                get(:t1, LAST_FRAME)
                asm.sltiu(:t2, :t0, VAR_FRAMES)
                asm.beq(:t2, :zero, "rt_card_task_busy")
                asm.addiu(:t0, :t0, 1)
                asm.bne(:t0, :t1, "rt_card_task_busy")
                get(:t0, Frame::FRAMES)
                get(:t1, LAST_AT)
                asm.subu(:t0, :t0, :t1)
                asm.sltiu(:t0, :t0, REWRITE_FRAMES)
                asm.bne(:t0, :zero, "rt_card_task_idle")

                asm.label("rt_card_task_busy")
                get(:t0, STATE)
                asm.sltiu(:t0, :t0, EMPTY)
                asm.beq(:t0, :zero, "rt_card_task_bound")
                get(:t0, Frame::FRAMES)
                get(:t1, FAILED_AT)
                asm.subu(:t0, :t0, :t1)
                asm.sltiu(:t0, :t0, RETRY_FRAMES)
                asm.bne(:t0, :zero, "rt_card_task_idle")
                asm.jal("rt_card_bind")
                asm.b("rt_card_task")

                # Before a first write the directory is read again, straight before it.
                asm.label("rt_card_task_bound")
                get(:t0, Card::TRUSTED)
                asm.bne(:t0, :zero, "rt_card_task_go")
                get(:t0, Frame::FRAMES)
                get(:t1, BOUND_AT)
                asm.subu(:t0, :t0, :t1)
                asm.sltiu(:t0, :t0, FRESH_FRAMES)
                asm.bne(:t0, :zero, "rt_card_task_go")
                asm.jal("rt_card_bind")
                asm.b("rt_card_task")

                asm.label("rt_card_task_go")
                get(:t0, STATE)
                asm.li(:t1, EMPTY)
                asm.bne(:t0, :t1, "rt_card_task_file")
                asm.jal("rt_card_create")
                asm.b("rt_card_task")

                asm.label("rt_card_task_file")
                get(:a0, Saving::HEAD)
                asm.jal("rt_card_entry")
                asm.move(:s1, :v0)
                asm.lw(:s0, 0, :v0) # the frame of save memory
                get(:t0, BLOCK_COUNT)
                asm.sll(:t0, :t0, 6)
                asm.addiu(:t1, :s0, 2)
                asm.sltu(:t2, :t1, :t0)
                asm.bne(:t2, :zero, "rt_card_task_write")
                asm.jal("rt_card_grow") { asm.move(:a0, :s0) }
                asm.b("rt_card_task")

                asm.label("rt_card_task_write")
                asm.li(:a0, memory[BUFFER])
                asm.addiu(:a1, :s1, 4)
                asm.jal("rt_card_copy") { asm.li(:a2, FRAME) }
                set(Saving::SEALED, 1) # a write of this frame now goes behind it, not over it
                asm.jal("rt_card_frame_of") { asm.addiu(:a0, :s0, 2) }
                asm.move(:a0, :v0)
                asm.li(:a1, memory[BUFFER])
                asm.jal("rt_card_write")
                put(:zero, Saving::SEALED)
                asm.bne(:v0, :zero, "rt_card_task_failed")
                asm.li(:a0, memory[MIRROR])
                asm.sll(:t0, :s0, Saving::FRAME_SHIFT)
                asm.addu(:a0, :a0, :t0)
                asm.li(:a1, memory[BUFFER])
                asm.jal("rt_card_copy") { asm.li(:a2, FRAME) }
                asm.jal("rt_card_drop") { asm.li(:a0, 1) }
                asm.addiu(:t0, :s0, 1)
                put(:t0, LAST_FRAME)
                get(:t0, Frame::FRAMES)
                put(:t0, LAST_AT)
                asm.b("rt_card_task")

                asm.label("rt_card_task_failed")
                asm.jal("rt_card_failed") { asm.move(:a0, :v0) }
                asm.b("rt_card_task")

                asm.label("rt_card_task_idle")
                asm.jal("rt_card_yield")
                asm.b("rt_card_task")
              end

              # rt_card_bind: the card's directory read, and the game's file found on it. At
              #   power-on the
              # file is read into save memory; later, it must hold what this run knows it wrote
              #   there.
              def emit_bind
                routine("rt_card_bind", :s0, :s1, :s2, :s3) do
                  put(:zero, Card::TRUSTED)
                  put(:zero, STATE)
                  emit_read_directory
                  emit_find_file
                  emit_walk_chain
                  emit_read_content
                  asm.label("rt_card_bind_bound")
                  get(:t0, Frame::FRAMES)
                  put(:t0, BOUND_AT)
                  return_from("rt_card_bind")

                  { "failed" => UNBOUND, "unusable" => UNUSABLE }.each do |what, state|
                    asm.label("rt_card_bind_#{what}")
                    get(:t0, BOOTING)
                    asm.beq(:t0, :zero, "rt_card_bind_#{what}_set")
                    asm.li(:a0, memory[Saving::IMAGE])
                    asm.li(:a2, file.bytes)
                    asm.jal("rt_card_fill_fresh") # none of a file half read is kept
                    asm.label("rt_card_bind_#{what}_set")
                    set(STATE, state)
                    get(:t0, Frame::FRAMES)
                    put(:t0, FAILED_AT)
                    return_from("rt_card_bind")
                  end
                end
              end

              # The sixteen frames of block 0: "MC" and fifteen directory frames, each with a
              # checksum.
              def emit_read_directory
                asm.move(:s0, :zero)
                asm.label("rt_card_bind_directory")
                asm.move(:a0, :s0)
                asm.jal("rt_card_directory_frame")
                asm.move(:a1, :v0)
                asm.jal("rt_card_read") { asm.move(:a0, :s0) }
                asm.bne(:v0, :zero, "rt_card_bind_failed")
                asm.jal("rt_card_directory_frame") { asm.move(:a0, :s0) }
                asm.jal("rt_card_xor") { asm.move(:a0, :v0) }
                asm.bne(:v0, :zero, "rt_card_bind_unusable")
                asm.addiu(:s0, :s0, 1)
                asm.slti(:t0, :s0, PS1Card::FILE_BLOCKS + 1)
                asm.bne(:t0, :zero, "rt_card_bind_directory")
                asm.li(:t0, memory[DIRECTORY])
                asm.lbu(:t1, 0, :t0)
                asm.lbu(:t2, 1, :t0)
                asm.sll(:t2, :t2, 8)
                asm.or(:t1, :t1, :t2)
                asm.li(:t2, "MC".unpack1("v"))
                asm.bne(:t1, :t2, "rt_card_bind_unusable")
              end

              # s0 = the block the file starts in; a card without one is bound EMPTY.
              def emit_find_file
                asm.li(:s0, 1)
                asm.label("rt_card_bind_find")
                asm.jal("rt_card_directory_frame") { asm.move(:a0, :s0) }
                asm.lbu(:t0, 0, :v0)
                asm.li(:t1, PS1Card::FIRST_BLOCK)
                asm.bne(:t0, :t1, "rt_card_bind_find_next")
                asm.jal("rt_card_named") { asm.move(:a0, :v0) }
                asm.bne(:v0, :zero, "rt_card_bind_walk")
                asm.label("rt_card_bind_find_next")
                asm.addiu(:s0, :s0, 1)
                asm.slti(:t0, :s0, PS1Card::FILE_BLOCKS + 1)
                asm.bne(:t0, :zero, "rt_card_bind_find")
                put(:zero, BLOCK_COUNT)
                set(STATE, EMPTY)
                asm.b("rt_card_bind_bound")
              end

              # The chain of blocks from s0 into BLOCKS; s1 = how many.
              def emit_walk_chain
                asm.label("rt_card_bind_walk")
                put(:s0, BLOCKS)
                asm.li(:s1, 1)
                asm.move(:s2, :s0)
                asm.label("rt_card_bind_chain")
                asm.jal("rt_card_directory_frame") { asm.move(:a0, :s2) }
                asm.lhu(:t0, PS1Card::NEXT_AT, :v0)
                asm.li(:t1, PS1Card::NO_BLOCK)
                asm.beq(:t0, :t1, "rt_card_bind_walked")
                asm.sltiu(:t1, :t0, PS1Card::FILE_BLOCKS)
                asm.beq(:t1, :zero, "rt_card_bind_unusable")
                asm.addiu(:s2, :t0, 1)
                asm.jal("rt_card_directory_frame") { asm.move(:a0, :s2) }
                asm.lbu(:t0, 0, :v0)
                asm.addiu(:t0, :t0, -PS1Card::MIDDLE_BLOCK)
                asm.sltiu(:t0, :t0, 2)
                asm.beq(:t0, :zero, "rt_card_bind_unusable")
                asm.li(:t0, PS1Card::FILE_BLOCKS)
                asm.beq(:s1, :t0, "rt_card_bind_unusable")
                asm.sll(:t0, :s1, 2)
                asm.addu(:t0, :t0, :gp)
                asm.sw(:s2, at(BLOCKS), :t0)
                asm.b("rt_card_bind_chain") { asm.addiu(:s1, :s1, 1) }
                asm.label("rt_card_bind_walked")
                put(:s1, BLOCK_COUNT)
              end

              # The file's frames of save memory read (s0 counting them, s3 how many): into save
              # memory at power-on; later compared with what this run knows is on the card, and with
              # the frame at the head of the queue, which may have reached the card before the card
              # stopped answering.
              def emit_read_content
                get(:t0, BOOTING)
                asm.bne(:t0, :zero, "rt_card_bind_content")
                get(:t0, Saving::OVERFLOWED)
                asm.bne(:t0, :zero, "rt_card_bind_unusable")
                asm.label("rt_card_bind_content")
                asm.sll(:s3, :s1, 6)
                asm.addiu(:s3, :s3, -2)
                asm.li(:t0, frames)
                asm.slt(:t1, :t0, :s3)
                asm.beq(:t1, :zero, "rt_card_bind_counted")
                asm.move(:s3, :t0)
                asm.label("rt_card_bind_counted")
                asm.move(:s0, :zero)
                asm.label("rt_card_bind_frame")
                asm.beq(:s0, :s3, "rt_card_bind_read")
                asm.jal("rt_card_frame_of") { asm.addiu(:a0, :s0, 2) }
                asm.sll(:t0, :s0, Saving::FRAME_SHIFT)
                get(:t1, BOOTING)
                asm.li(:a1, memory[BUFFER])
                asm.beq(:t1, :zero, "rt_card_bind_into")
                asm.li(:a1, memory[Saving::IMAGE])
                asm.addu(:a1, :a1, :t0)
                asm.label("rt_card_bind_into")
                asm.jal("rt_card_read") { asm.move(:a0, :v0) }
                asm.bne(:v0, :zero, "rt_card_bind_failed")
                get(:t0, BOOTING)
                asm.bne(:t0, :zero, "rt_card_bind_next")
                asm.li(:a0, memory[BUFFER])
                asm.li(:a1, memory[MIRROR])
                asm.sll(:t0, :s0, Saving::FRAME_SHIFT)
                asm.jal("rt_card_same") { asm.addu(:a1, :a1, :t0) }
                asm.bne(:v0, :zero, "rt_card_bind_next")
                get(:t0, Saving::COUNT)
                asm.beq(:t0, :zero, "rt_card_bind_unusable")
                get(:a0, Saving::HEAD)
                asm.jal("rt_card_entry")
                asm.lw(:t0, 0, :v0)
                asm.bne(:t0, :s0, "rt_card_bind_unusable")
                asm.addiu(:a1, :v0, 4)
                asm.li(:a0, memory[BUFFER])
                asm.jal("rt_card_same")
                asm.beq(:v0, :zero, "rt_card_bind_unusable")
                asm.label("rt_card_bind_next")
                asm.b("rt_card_bind_frame") { asm.addiu(:s0, :s0, 1) }
                asm.label("rt_card_bind_read")
                get(:t0, BOOTING)
                asm.beq(:t0, :zero, "rt_card_bind_found")
                asm.li(:a0, memory[MIRROR])
                asm.li(:a1, memory[Saving::IMAGE])
                asm.li(:a2, file.bytes)
                asm.jal("rt_card_copy")
                asm.label("rt_card_bind_found")
                set(STATE, FOUND)
              end

              # rt_card_create: the file made on a card with room: as many free blocks as the save
              #   needs,
              # its title, icon and data written first, and its directory frames last, the first
              #   block's
              # last of all. What is written is save memory as it stands now, so what was queued
              #   before is
              # in it.
              def emit_create
                routine("rt_card_create", :s0, :s1, :s2, :s3) do
                  asm.jal("rt_card_blocks_needed") { asm.move(:a0, :zero) }
                  asm.move(:s0, :v0)
                  put(:zero, BLOCK_COUNT)
                  asm.move(:s1, :zero)
                  asm.li(:s2, 1)
                  emit_gather_free("rt_card_create", "rt_card_create_made")
                  asm.label("rt_card_create_full")
                  set(STATE, UNUSABLE)
                  get(:t0, Frame::FRAMES)
                  put(:t0, FAILED_AT)
                  return_from("rt_card_create")

                  asm.label("rt_card_create_made")
                  put(:s0, BLOCK_COUNT)
                  asm.li(:a0, memory[MIRROR])
                  asm.li(:a1, memory[Saving::IMAGE])
                  asm.li(:a2, file.bytes)
                  asm.jal("rt_card_copy")
                  get(:t0, Saving::COUNT)
                  put(:t0, Saving::SEALED)
                  asm.jal("rt_card_write_title") { asm.move(:a0, :s0) }
                  asm.bne(:v0, :zero, "rt_card_create_failed")
                  asm.jal("rt_card_frame_of") { asm.li(:a0, 1) }
                  asm.la(:a1, "rt_card_icon")
                  asm.jal("rt_card_write") { asm.move(:a0, :v0) }
                  asm.bne(:v0, :zero, "rt_card_create_failed")
                  asm.li(:a0, 2)
                  asm.jal("rt_card_write_data") { asm.sll(:a1, :s0, 6) }
                  asm.bne(:v0, :zero, "rt_card_create_failed")
                  asm.addiu(:s3, :s0, -1)
                  asm.label("rt_card_create_entry")
                  asm.move(:a0, :s3)
                  asm.jal("rt_card_chain_entry") { asm.move(:a1, :s0) }
                  asm.bne(:v0, :zero, "rt_card_create_failed")
                  asm.addiu(:s3, :s3, -1)
                  asm.bgez(:s3, "rt_card_create_entry")
                  set(STATE, FOUND)
                  get(:a0, Saving::SEALED)
                  asm.jal("rt_card_drop")
                  put(:zero, Saving::SEALED)
                  return_from("rt_card_create")

                  asm.label("rt_card_create_failed")
                  put(:zero, Saving::SEALED)
                  asm.jal("rt_card_failed") { asm.move(:a0, :v0) }
                end
              end

              # Free blocks, from s2 up, added to BLOCKS from place s1 until it holds s0: then on to
              # +found+. Falls through where the card has too few. +name+ starts the labels.
              def emit_gather_free(name, found)
                asm.label("#{name}_free")
                asm.jal("rt_card_is_free") { asm.move(:a0, :s2) }
                asm.beq(:v0, :zero, "#{name}_taken")
                asm.sll(:t0, :s1, 2)
                asm.addu(:t0, :t0, :gp)
                asm.sw(:s2, at(BLOCKS), :t0)
                asm.addiu(:s1, :s1, 1)
                asm.beq(:s1, :s0, found)
                asm.label("#{name}_taken")
                asm.addiu(:s2, :s2, 1)
                asm.slti(:t0, :s2, PS1Card::FILE_BLOCKS + 1)
                asm.bne(:t0, :zero, "#{name}_free")
              end

              # rt_card_grow: a file too short for the frame a0 of save memory given more blocks.
              #   Its new
              # blocks and their directory frames are written first, then the old last block is
              #   pointed at
              # them, and the first block's frame told the new size.
              def emit_grow
                routine("rt_card_grow", :s0, :s1, :s2, :s3, :s4) do
                  asm.addiu(:t0, :a0, 1)
                  asm.jal("rt_card_blocks_needed") { asm.sll(:a0, :t0, Saving::FRAME_SHIFT) }
                  get(:s4, BLOCK_COUNT) # the blocks it has
                  asm.addiu(:t0, :s4, 1)
                  asm.slt(:t1, :v0, :t0)
                  asm.beq(:t1, :zero, "rt_card_grow_counted")
                  asm.move(:v0, :t0)
                  asm.label("rt_card_grow_counted")
                  asm.move(:s0, :v0)
                  asm.slti(:t0, :s0, PS1Card::FILE_BLOCKS + 1)
                  asm.beq(:t0, :zero, "rt_card_grow_full")
                  asm.move(:s1, :s4)
                  asm.li(:s2, 1)
                  emit_gather_free("rt_card_grow", "rt_card_grow_made")
                  asm.label("rt_card_grow_full")
                  set(STATE, UNUSABLE)
                  get(:t0, Frame::FRAMES)
                  put(:t0, FAILED_AT)
                  return_from("rt_card_grow")

                  # The new part of save memory as it stands, known to be on the card once written.
                  asm.label("rt_card_grow_made")
                  asm.sll(:s3, :s4, 6)
                  asm.addiu(:t0, :s3, -2)
                  asm.sll(:t0, :t0, Saving::FRAME_SHIFT) # where in save memory the new blocks start
                  asm.li(:a2, file.bytes)
                  asm.subu(:a2, :a2, :t0)
                  asm.blez(:a2, "rt_card_grow_copied")
                  asm.li(:a0, memory[MIRROR])
                  asm.addu(:a0, :a0, :t0)
                  asm.li(:a1, memory[Saving::IMAGE])
                  asm.jal("rt_card_copy") { asm.addu(:a1, :a1, :t0) }
                  asm.label("rt_card_grow_copied")
                  asm.move(:a0, :s3)
                  asm.jal("rt_card_write_data") { asm.sll(:a1, :s0, 6) }
                  asm.bne(:v0, :zero, "rt_card_grow_failed")
                  asm.addiu(:s3, :s0, -1)
                  asm.label("rt_card_grow_entry")
                  asm.move(:a0, :s3)
                  asm.jal("rt_card_chain_entry") { asm.move(:a1, :s0) }
                  asm.bne(:v0, :zero, "rt_card_grow_failed")
                  asm.addiu(:s3, :s3, -1)
                  asm.addiu(:t0, :s4, -1) # down to the old last block, which points at the new ones
                  asm.slt(:t1, :s3, :t0)
                  asm.beq(:t1, :zero, "rt_card_grow_entry")
                  asm.li(:t0, 1)
                  asm.beq(:s4, :t0, "rt_card_grow_sized")
                  asm.move(:a0, :zero)
                  asm.jal("rt_card_chain_entry") { asm.move(:a1, :s0) }
                  asm.bne(:v0, :zero, "rt_card_grow_failed")
                  asm.label("rt_card_grow_sized")
                  put(:s0, BLOCK_COUNT)
                  asm.jal("rt_card_write_title") { asm.move(:a0, :s0) }
                  asm.bne(:v0, :zero, "rt_card_grow_failed")
                  return_from("rt_card_grow")

                  asm.label("rt_card_grow_failed")
                  asm.jal("rt_card_failed") { asm.move(:a0, :v0) }
                end
              end

              # rt_card_write_data: the file's frames from a0 up to a1 written from what is known to
              #   be on
              # the card (MIRROR), FFh past the end of save memory. v0 = how the last one went.
              def emit_write_data
                routine("rt_card_write_data", :s0, :s1) do
                  asm.move(:s0, :a0)
                  asm.move(:s1, :a1)
                  asm.label("rt_card_write_data_frame")
                  asm.move(:v0, :zero)
                  asm.beq(:s0, :s1, "rt_card_write_data_return")
                  asm.addiu(:t0, :s0, -2)
                  asm.sltiu(:t1, :t0, frames)
                  asm.li(:a1, memory[BUFFER])
                  asm.beq(:t1, :zero, "rt_card_write_data_fresh")
                  asm.sll(:t0, :t0, Saving::FRAME_SHIFT)
                  asm.li(:a1, memory[MIRROR])
                  asm.b("rt_card_write_data_ready") { asm.addu(:a1, :a1, :t0) }
                  asm.label("rt_card_write_data_fresh")
                  asm.move(:a0, :a1)
                  asm.jal("rt_card_fill_fresh") { asm.li(:a2, FRAME) }
                  asm.li(:a1, memory[BUFFER])
                  asm.label("rt_card_write_data_ready")
                  asm.jal("rt_card_frame_of") { asm.move(:a0, :s0) }
                  asm.jal("rt_card_write") { asm.move(:a0, :v0) }
                  asm.bne(:v0, :zero, "rt_card_write_data_return")
                  asm.b("rt_card_write_data_frame") { asm.addiu(:s0, :s0, 1) }
                end

                # rt_card_write_title: the file's title frame, saying a0 blocks, written.
                routine("rt_card_write_title", :s0) do
                  asm.move(:s0, :a0)
                  asm.li(:a0, memory[BUFFER])
                  asm.la(:a1, "rt_card_title")
                  asm.jal("rt_card_copy") { asm.li(:a2, FRAME) }
                  asm.li(:t0, memory[BUFFER])
                  asm.sb(:s0, PS1Card::BLOCKS_AT, :t0)
                  asm.jal("rt_card_frame_of") { asm.move(:a0, :zero) }
                  asm.li(:a1, memory[BUFFER])
                  asm.jal("rt_card_write") { asm.move(:a0, :v0) }
                end
              end

              # The directory frames. rt_card_chain_entry: block a0 (from nought) of the file's
              # chain of a1 blocks written, its state, the file's size in its first and the block
              # after it.
              def emit_entries
                asm.label("rt_card_chain_entry")
                asm.sll(:t0, :a0, 2)
                asm.addu(:t0, :t0, :gp)
                asm.lw(:t1, at(BLOCKS), :t0) # this block
                asm.move(:a2, :zero)
                asm.move(:a3, :zero)
                asm.addiu(:t2, :a1, -1)
                asm.slt(:t3, :a0, :t2)
                asm.beq(:t3, :zero, "rt_card_chain_entry_last")
                asm.lw(:a3, at(BLOCKS) + 4, :t0)
                asm.label("rt_card_chain_entry_last")
                asm.li(:t4, PS1Card::LAST_BLOCK)
                asm.beq(:a0, :t2, "rt_card_chain_entry_placed")
                asm.li(:t4, PS1Card::MIDDLE_BLOCK)
                asm.label("rt_card_chain_entry_placed")
                asm.bne(:a0, :zero, "rt_card_chain_entry_put")
                asm.sll(:a2, :a1, 13) # the file's size in bytes, 8K a block
                asm.li(:t4, PS1Card::FIRST_BLOCK)
                asm.label("rt_card_chain_entry_put")
                asm.move(:a0, :t1)
                asm.b("rt_card_put_entry") { asm.move(:a1, :t4) }

                # rt_card_put_entry: the directory frame of block a0 made and written: state a1,
                #   size a2, the
                # block after a3 (nought for none), and the file's name; v0 = how it went.
                asm.label("rt_card_put_entry")
                asm.li(:t0, memory[DIRECTORY])
                asm.sll(:t1, :a0, 7)
                asm.addu(:t0, :t0, :t1)
                asm.move(:t1, :zero)
                asm.label("rt_card_put_entry_clear")
                asm.addu(:t2, :t0, :t1)
                asm.sw(:zero, 0, :t2)
                asm.addiu(:t1, :t1, 4)
                asm.slti(:t2, :t1, FRAME)
                asm.bne(:t2, :zero, "rt_card_put_entry_clear")
                asm.sb(:a1, 0, :t0)
                asm.sw(:a2, PS1Card::SIZE_AT, :t0)
                asm.addiu(:t1, :a3, -1)
                asm.bne(:a3, :zero, "rt_card_put_entry_linked")
                asm.li(:t1, PS1Card::NO_BLOCK)
                asm.label("rt_card_put_entry_linked")
                asm.sh(:t1, PS1Card::NEXT_AT, :t0)
                asm.la(:t1, "rt_card_name")
                asm.li(:t2, PS1Card::NAME_BYTES)
                asm.addiu(:t3, :t0, PS1Card::NAME_AT)
                asm.label("rt_card_put_entry_name")
                asm.lbu(:t4, 0, :t1)
                asm.addiu(:t1, :t1, 1)
                asm.sb(:t4, 0, :t3)
                asm.addiu(:t2, :t2, -1)
                asm.bne(:t2, :zero, "rt_card_put_entry_name") { asm.addiu(:t3, :t3, 1) }
                asm.move(:t1, :zero)
                asm.move(:t4, :zero)
                asm.label("rt_card_put_entry_sum")
                asm.addu(:t2, :t0, :t1)
                asm.lbu(:t3, 0, :t2)
                asm.addiu(:t1, :t1, 1)
                asm.xor(:t4, :t4, :t3)
                asm.slti(:t2, :t1, PS1Card::CHECKSUM_AT)
                asm.bne(:t2, :zero, "rt_card_put_entry_sum")
                asm.sb(:t4, PS1Card::CHECKSUM_AT, :t0)
                asm.b("rt_card_write") { asm.move(:a1, :t0) }
              end

              def emit_free_and_named
                # rt_card_is_free: v0 = 1 if block a0 can take part of the file: free, deleted, or a
                #   middle
                # or last block of this name that is not part of the file, left by a file never
                #   finished.
                routine("rt_card_is_free", :s0) do
                  asm.move(:s0, :a0)
                  asm.jal("rt_card_directory_frame")
                  asm.lbu(:t0, 0, :v0)
                  asm.andi(:t1, :t0, 0xFC)
                  asm.li(:t2, PS1Card::FREE_BLOCK)
                  asm.beq(:t1, :t2, "rt_card_is_free_yes")
                  asm.addiu(:t1, :t0, -PS1Card::MIDDLE_BLOCK)
                  asm.sltiu(:t1, :t1, 2)
                  asm.beq(:t1, :zero, "rt_card_is_free_no")
                  asm.jal("rt_card_named") { asm.move(:a0, :v0) }
                  asm.beq(:v0, :zero, "rt_card_is_free_no")
                  get(:t1, BLOCK_COUNT)
                  asm.move(:t0, :zero)
                  asm.label("rt_card_is_free_own")
                  asm.beq(:t0, :t1, "rt_card_is_free_yes")
                  asm.sll(:t2, :t0, 2)
                  asm.addu(:t2, :t2, :gp)
                  asm.lw(:t3, at(BLOCKS), :t2)
                  asm.beq(:t3, :s0, "rt_card_is_free_no")
                  asm.b("rt_card_is_free_own") { asm.addiu(:t0, :t0, 1) }
                  asm.label("rt_card_is_free_no")
                  asm.move(:v0, :zero)
                  return_from("rt_card_is_free")
                  asm.label("rt_card_is_free_yes")
                  asm.li(:v0, 1)
                end

                # rt_card_named: v0 = 1 if the directory frame at a0 has the file's name.
                asm.label("rt_card_named")
                asm.la(:t0, "rt_card_name")
                asm.addiu(:t1, :a0, PS1Card::NAME_AT)
                asm.li(:t2, PS1Card::NAME_BYTES + 1)
                asm.label("rt_card_named_letter")
                asm.lbu(:t3, 0, :t0)
                asm.lbu(:t4, 0, :t1)
                asm.addiu(:t0, :t0, 1)
                asm.addiu(:t1, :t1, 1)
                asm.bne(:t3, :t4, "rt_card_named_no")
                asm.addiu(:t2, :t2, -1)
                asm.bne(:t2, :zero, "rt_card_named_letter")
                asm.jr(:ra) { asm.li(:v0, 1) }
                asm.label("rt_card_named_no")
                asm.jr(:ra) { asm.move(:v0, :zero) }
              end

              # rt_card_blocks_needed: v0 = the blocks of a file that keeps every byte of save
              #   memory that
              # is not FFh, what the game's records take, and a0 bytes of it.
              def emit_blocks_needed
                asm.label("rt_card_blocks_needed")
                asm.li(:t1, memory[Saving::IMAGE])
                asm.li(:t0, memory[Saving::IMAGE] + file.bytes)
                asm.li(:t3, -1)
                asm.label("rt_card_blocks_needed_scan")
                asm.beq(:t0, :t1, "rt_card_blocks_needed_found")
                asm.addiu(:t0, :t0, -4)
                asm.lw(:t2, 0, :t0)
                asm.beq(:t2, :t3, "rt_card_blocks_needed_scan")
                asm.addiu(:t0, :t0, 4)
                asm.label("rt_card_blocks_needed_found")
                asm.subu(:t0, :t0, :t1) # bytes used
                asm.sltu(:t3, :t0, :a0)
                asm.beq(:t3, :zero, "rt_card_blocks_needed_asked")
                asm.move(:t0, :a0)
                asm.label("rt_card_blocks_needed_asked")
                asm.li(:t2, file.filled)
                asm.sltu(:t3, :t0, :t2)
                asm.beq(:t3, :zero, "rt_card_blocks_needed_filled")
                asm.move(:t0, :t2)
                asm.label("rt_card_blocks_needed_filled")
                asm.addiu(:t0, :t0, PS1Card::HEAD_BYTES + PS1Card::BLOCK - 1)
                asm.jr(:ra) { asm.srl(:v0, :t0, 13) }
              end

              def emit_small
                # rt_card_read and rt_card_write: a frame of the card (a0) into or from a1.
                { "read" => Card::READ, "write" => Card::WRITE }.each do |what, command|
                  asm.label("rt_card_#{what}")
                  asm.move(:a2, :a1)
                  asm.move(:a1, :a0)
                  asm.b("rt_card_frame") { asm.li(:a0, command) }
                end

                # rt_card_frame_of: v0 = the card's frame holding the file's frame a0. Changes t0
                #   and t1.
                asm.label("rt_card_frame_of")
                asm.srl(:t0, :a0, 6)
                asm.sll(:t0, :t0, 2)
                asm.addu(:t0, :t0, :gp)
                asm.lw(:t0, at(BLOCKS), :t0)
                asm.andi(:t1, :a0, PS1Card::FRAMES_A_BLOCK - 1)
                asm.sll(:t0, :t0, 6)
                asm.jr(:ra) { asm.addu(:v0, :t0, :t1) }

                # rt_card_directory_frame: v0 = where the directory frame of block a0 is kept.
                #   Changes t0.
                asm.label("rt_card_directory_frame")
                asm.sll(:t0, :a0, 7)
                asm.li(:v0, memory[DIRECTORY])
                asm.jr(:ra) { asm.addu(:v0, :v0, :t0) }

                # rt_card_xor: v0 = the XOR of the frame at a0's bytes, nought where its checksum is
                #   right.
                asm.label("rt_card_xor")
                asm.li(:t0, FRAME)
                asm.move(:v0, :zero)
                asm.label("rt_card_xor_byte")
                asm.lbu(:t1, 0, :a0)
                asm.addiu(:a0, :a0, 1)
                asm.addiu(:t0, :t0, -1)
                asm.bne(:t0, :zero, "rt_card_xor_byte") { asm.xor(:v0, :v0, :t1) }
                asm.jr(:ra)

                # rt_card_same: v0 = 1 if the frames at a0 and a1 hold the same bytes.
                asm.label("rt_card_same")
                asm.li(:t2, FRAME / 4)
                asm.label("rt_card_same_word")
                asm.lw(:t0, 0, :a0)
                asm.lw(:t1, 0, :a1)
                asm.addiu(:a0, :a0, 4)
                asm.addiu(:a1, :a1, 4)
                asm.bne(:t0, :t1, "rt_card_same_no")
                asm.addiu(:t2, :t2, -1)
                asm.bne(:t2, :zero, "rt_card_same_word")
                asm.jr(:ra) { asm.li(:v0, 1) }
                asm.label("rt_card_same_no")
                asm.jr(:ra) { asm.move(:v0, :zero) }

                # rt_card_fill_fresh: a2 bytes (a multiple of four) from a0 made FFh, as save memory
                #   nothing
                # was saved in reads.
                asm.label("rt_card_fill_fresh")
                asm.li(:t0, -1)
                asm.label("rt_card_fill_fresh_word")
                asm.sw(:t0, 0, :a0)
                asm.addiu(:a2, :a2, -4)
                asm.bne(:a2, :zero, "rt_card_fill_fresh_word") { asm.addiu(:a0, :a0, 4) }
                asm.jr(:ra)

                # rt_card_drop: a0 entries off the head of the queue.
                asm.label("rt_card_drop")
                get(:t0, Saving::HEAD)
                get(:t1, Saving::COUNT)
                asm.addu(:t0, :t0, :a0)
                asm.li(:t2, Saving::Sizes.new(bytes: file.bytes).queue_entries)
                asm.sltu(:t3, :t0, :t2)
                asm.bne(:t3, :zero, "rt_card_drop_within")
                asm.subu(:t0, :t0, :t2)
                asm.label("rt_card_drop_within")
                put(:t0, Saving::HEAD)
                asm.subu(:t1, :t1, :a0)
                put(:t1, Saving::COUNT)
                asm.jr(:ra)

                # rt_card_failed: a write that failed (a0 = how) leaves the card to be read again,
                #   at once
                # where another card was put in.
                asm.label("rt_card_failed")
                put(:zero, STATE)
                put(:zero, Card::TRUSTED)
                get(:t0, Frame::FRAMES)
                asm.li(:t1, Card::CHANGED)
                asm.bne(:a0, :t1, "rt_card_failed_later")
                asm.addiu(:t0, :t0, -RETRY_FRAMES)
                asm.label("rt_card_failed_later")
                put(:t0, FAILED_AT)
                asm.jr(:ra)
              end

              def emit_constants
                asm.align
                asm.label("rt_card_name")
                file.name.b.ljust(PS1Card::NAME_BYTES + 4, "\0").each_byte { |byte| asm.data_bytes(byte) }
                asm.align
                asm.label("rt_card_title")
                PS1Card.title_frame(file.title, 0).each_byte { |byte| asm.data_bytes(byte) }
                asm.label("rt_card_icon")
                PS1Card.icon_frame.each_byte { |byte| asm.data_bytes(byte) }
                asm.align
              end
            end
          end
        end
      end
    end
  end
end
