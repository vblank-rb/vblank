# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        # The PlayStation's maths chip, the Geometry Transformation Engine (GTE), worked out in Ruby
        # to the bit: what each command leaves in each register, flags and all, for what was put in.
        # It is what a game's 3D is checked against where the program hands the work to the chip.
        #
        # The chip is the processor's second coprocessor. It keeps registers of its own: a program
        # moves numbers into them, runs one command, and moves the answers out. Its commands turn a
        # point by a matrix and move it (#mvmva), put it on the screen (#rtps, or #rtpt for three at
        # once), give which way round three screen points go (#nclip) and average three or four
        # depths (#avsz3, #avsz4).
        #
        # This follows psx-spx, "Geometry Transformation Engine (GTE)",
        # https://psx-spx.consoledev.net/geometrytransformationenginegte/
        # except where a comment says it rests on Beetle PSX alone, the emulator's chip, because
        # the page does not say or says otherwise.
        #
        # ### Numbers
        #
        # Matrices and vectors are signed 16-bit numbers, a matrix's with 12 bits of fraction, so
        # one whole is 4,096. Translations are signed 32 bits. A sum of products is worked in 44
        # bits, and where a command's +sf+ bit is set, as it usually is, the fraction is then
        # shifted off, which rounds down. A result too big for its register is held at the
        # register's limit, and a bit of the FLAG register is set.
        class GTE
          # The data registers, by the number MTC2, MFC2, LWC2 and SWC2 name them by.
          DATA_REGISTERS = Ractor.make_shareable(
            %i[vxy0 vz0 vxy1 vz1 vxy2 vz2 rgbc otz ir0 ir1 ir2 ir3 sxy0 sxy1 sxy2 sxyp sz0 sz1 sz2 sz3 rgb0 rgb1
               rgb2 res1 mac0 mac1 mac2 mac3 irgb orgb lzcs lzcr].each_with_index.to_h
          )
          # The control registers, by the number CTC2 and CFC2 name them by (psx-spx numbers them
          # from 32).
          CONTROL_REGISTERS = Ractor.make_shareable(
            %i[rt11_12 rt13_21 rt22_23 rt31_32 rt33 trx try trz l11_12 l13_21 l22_23 l31_32 l33 rbk gbk bbk
               lr12 lr3_lg1 lg23 lb12 lb3 rfc gfc bfc ofx ofy h dqa dqb zsf3 zsf4 flag].each_with_index.to_h
          )

          # The commands, by the opcode in a command word's low six bits.
          OPCODES = Ractor.make_shareable({ rtps: 0x01, nclip: 0x06, mvmva: 0x12, avsz3: 0x2D, avsz4: 0x2E, rtpt: 0x30 })
          # What MVMVA's two-bit fields name, in their order.
          MATRICES = %i[rotation light color garbage].freeze
          VECTORS = %i[v0 v1 v2 ir].freeze
          TRANSLATIONS = %i[translation background far_color none].freeze

          # The bits of a command word: sf, lm, and where each of MVMVA's fields starts.
          SF_BIT = 1 << 19
          LM_BIT = 1 << 10
          MATRIX_SHIFT = 17
          VECTOR_SHIFT = 15
          TRANSLATION_SHIFT = 13
          COMMAND_PREFIX = 0x4A00_0000 # COP2 with the bit that makes it a command

          # FLAG's bits (psx-spx, "FLAG"). The first three of each pair of lists are MAC1 to MAC3
          # and IR1 to IR3.
          MAC_OVER = [30, 29, 28].freeze
          MAC_UNDER = [27, 26, 25].freeze
          IR_SATURATED = [24, 23, 22].freeze
          SZ_SATURATED = 18
          DIVIDE_OVERFLOW = 17
          MAC0_OVER = 16
          MAC0_UNDER = 15
          SX_SATURATED = 14
          SY_SATURATED = 13
          IR0_SATURATED = 12
          # Bit 31 is set when any of bits 30 to 23 or 18 to 13 is.
          ERROR_BITS = 0x7F87_E000
          # The bits CTC2 can write.
          WRITABLE_FLAGS = 0x7FFF_F000

          # The table the chip's division starts its reciprocal from (psx-spx, "GTE Division
          # Inaccuracy").
          RECIPROCAL_TABLE = Ractor.make_shareable(
            Array.new(0x101) { |i| [0, (((0x40000 / (i + 0x100)) + 1) / 2) - 0x101].max }
          )
          # What the division gives where it overflows, and its most.
          MOST_QUOTIENT = 0x1FFFF

          # The word the processor runs command +name+ by, with what picks what it works on.
          # +matrix+, +vector+ and +translation+ are MVMVA's (MATRICES, VECTORS, TRANSLATIONS). +sf+
          # is on for the commands that turn points, unless given: it takes a turned point back to
          # whole numbers.
          def self.command_word(name, sf: nil, lm: false, matrix: :rotation, vector: :v0, translation: :translation)
            sf = %i[rtps rtpt mvmva].include?(name) if sf.nil?
            word = COMMAND_PREFIX | OPCODES.fetch(name) | (sf ? SF_BIT : 0) | (lm ? LM_BIT : 0)
            return word unless name == :mvmva

            word | (MATRICES.index(matrix) << MATRIX_SHIFT) | (VECTORS.index(vector) << VECTOR_SHIFT) |
              (TRANSLATIONS.index(translation) << TRANSLATION_SHIFT)
          end

          def initialize
            @vectors_in = Array.new(3) { [0, 0, 0] } # V0 to V2
            @rgbc = 0
            @otz = 0
            @ir = [0, 0, 0, 0]                     # IR0 to IR3
            @screen_points = Array.new(3) { [0, 0] } # SXY0 to SXY2, the last three points on the screen
            @depths = [0, 0, 0, 0]                 # SZ0 to SZ3, the last four depths
            @mac = [0, 0, 0, 0]                    # MAC0 to MAC3
            @matrices = { rotation: Array.new(9, 0), light: Array.new(9, 0), color: Array.new(9, 0) }
            @added = { translation: [0, 0, 0], background: [0, 0, 0], far_color: [0, 0, 0] }
            @offset_x = 0
            @offset_y = 0
            @h = 0
            @dqa = 0
            @dqb = 0
            @zsf3 = 0
            @zsf4 = 0
            @flags = 0
          end

          # Writes the data or control register +name+ as MTC2 or CTC2 would with the 32 bits
          # +word+.
          def write(name, word)
            word &= 0xFFFF_FFFF
            case name
            when :vxy0, :vxy1, :vxy2 then @vectors_in[name[-1].to_i][0, 2] = halves(word)
            when :vz0, :vz1, :vz2 then @vectors_in[name[-1].to_i][2] = signed(word, 16)
            when :rgbc then @rgbc = word
            when :otz then @otz = word & 0xFFFF
            when :ir0, :ir1, :ir2, :ir3 then @ir[name[-1].to_i] = signed(word, 16)
            when :sxy0, :sxy1, :sxy2 then @screen_points[name[-1].to_i] = halves(word)
            when :sxyp then push_screen_point(*halves(word))
            when :sz0, :sz1, :sz2, :sz3 then @depths[name[-1].to_i] = word & 0xFFFF
            when :mac0, :mac1, :mac2, :mac3 then @mac[name[-1].to_i] = signed(word, 32)
            else write_control(name, word)
            end
          end

          # What MFC2 or CFC2 reads from the register +name+: 32 bits, the narrow registers extended
          # as the chip extends them.
          def read(name)
            word = case name
                   when :vxy0, :vxy1, :vxy2 then packed(*@vectors_in[name[-1].to_i].first(2))
                   when :vz0, :vz1, :vz2 then @vectors_in[name[-1].to_i][2]
                   when :rgbc then @rgbc
                   when :otz then @otz
                   when :ir0, :ir1, :ir2, :ir3 then @ir[name[-1].to_i]
                   when :sxy0, :sxy1, :sxy2 then packed(*@screen_points[name[-1].to_i])
                   when :sxyp then packed(*@screen_points[2])
                   when :sz0, :sz1, :sz2, :sz3 then @depths[name[-1].to_i]
                   when :mac0, :mac1, :mac2, :mac3 then @mac[name[-1].to_i]
                   else read_control(name)
                   end
            word & 0xFFFF_FFFF
          end

          # Runs the command a command word names (#command_word).
          def execute(word)
            sf = word.anybits?(SF_BIT)
            lm = word.anybits?(LM_BIT)
            case OPCODES.key(word & 0x3F)
            when :rtps then rtps(sf: sf, lm: lm)
            when :rtpt then rtpt(sf: sf, lm: lm)
            when :nclip then nclip
            when :avsz3 then avsz3
            when :avsz4 then avsz4
            when :mvmva
              mvmva(matrix: MATRICES[(word >> MATRIX_SHIFT) & 3], vector: VECTORS[(word >> VECTOR_SHIFT) & 3],
                    translation: TRANSLATIONS[(word >> TRANSLATION_SHIFT) & 3], sf: sf, lm: lm)
            else
              raise ArgumentError, format("the model has no GTE command %08x", word)
            end
          end

          # Puts V0 on the screen: turns it by the rotation matrix, moves it by the translation, and
          # divides by its depth. The turned point is left in MAC1-3 and IR1-3, its depth joins SZ,
          # its screen point joins SXY, and IR0 is how much of the far colour its depth asks for.
          def rtps(sf: true, lm: false)
            @flags = 0
            depth_cue(project(@vectors_in[0], sf, lm))
          end

          # #rtps for V0, V1 and V2 in turn, with IR0 worked out for the last alone. psx-spx has
          # RTPT repeat RTPS, which would work IR0 out for each; that only the last is rests on
          # Beetle PSX.
          def rtpt(sf: true, lm: false)
            @flags = 0
            quotient = @vectors_in.map { |vector| project(vector, sf, lm) }.last
            depth_cue(quotient)
          end

          # Multiplies a matrix by a vector and adds a translation, leaving the three sums in MAC1-3
          # and IR1-3.
          def mvmva(matrix: :rotation, vector: :v0, translation: :translation, sf: true, lm: false)
            @flags = 0
            numbers = matrix == :garbage ? garbage_matrix : @matrices.fetch(matrix)
            point = vector == :ir ? @ir[1, 3] : @vectors_in[VECTORS.index(vector)].dup
            added = translation == :none ? [0, 0, 0] : @added.fetch(translation)
            shift = sf ? 12 : 0
            sums = Array.new(3) do |row|
              products = numbers[row * 3, 3].zip(point).map { |number, part| number * part }
              next sum_row(row, added[row] << 12, products) unless translation == :far_color

              far_color_row(row, added[row], products, shift)
            end
            keep_sums(sums, shift, lm, 0...3)
          end

          # Which way round the three screen points go: twice the area between them, in MAC0,
          # negative one way and positive the other, and nought for three in a line.
          def nclip
            @flags = 0
            (x0, y0), (x1, y1), (x2, y2) = @screen_points
            keep_mac0((x0 * y1) + (x1 * y2) + (x2 * y0) - (x0 * y2) - (x1 * y0) - (x2 * y1))
          end

          # The average of the last three depths, times ZSF3, in OTZ.
          def avsz3 = average_depth(@zsf3, @depths[1, 3])

          # The average of all four depths, times ZSF4, in OTZ.
          def avsz4 = average_depth(@zsf4, @depths)

          # H divided by +depth+ as the chip divides them, with 16 bits of fraction: a reciprocal
          # from a table, improved twice, then multiplied (psx-spx, "GTE Division Inaccuracy"). It
          # is not the true quotient, but what the chip gives. Where +h+ is twice +depth+ or more,
          # it overflows.
          def divide(h, depth)
            unless h < depth * 2
              flag(DIVIDE_OVERFLOW)
              return MOST_QUOTIENT
            end
            zeros = 16 - depth.bit_length
            number = h << zeros
            divisor = depth << zeros
            estimate = RECIPROCAL_TABLE[(divisor - 0x7FC0) >> 7] + 0x101
            improved = (0x200_0080 - (divisor * estimate)) >> 8
            reciprocal = (0x80 + (improved * estimate)) >> 8
            [MOST_QUOTIENT, ((number * reciprocal) + 0x8000) >> 16].min
          end

          private

          def write_control(name, word)
            case name
            when :rt11_12, :rt13_21, :rt22_23, :rt31_32, :rt33 then write_matrix(:rotation, CONTROL_REGISTERS[name], word)
            when :l11_12, :l13_21, :l22_23, :l31_32, :l33 then write_matrix(:light, CONTROL_REGISTERS[name] - 8, word)
            when :lr12, :lr3_lg1, :lg23, :lb12, :lb3 then write_matrix(:color, CONTROL_REGISTERS[name] - 16, word)
            when :trx, :try, :trz then @added[:translation][CONTROL_REGISTERS[name] - 5] = signed(word, 32)
            when :rbk, :gbk, :bbk then @added[:background][CONTROL_REGISTERS[name] - 13] = signed(word, 32)
            when :rfc, :gfc, :bfc then @added[:far_color][CONTROL_REGISTERS[name] - 21] = signed(word, 32)
            when :ofx then @offset_x = signed(word, 32)
            when :ofy then @offset_y = signed(word, 32)
            when :h then @h = word & 0xFFFF
            when :dqa then @dqa = signed(word, 16)
            when :dqb then @dqb = signed(word, 32)
            when :zsf3 then @zsf3 = signed(word, 16)
            when :zsf4 then @zsf4 = signed(word, 16)
            when :flag then @flags = word & WRITABLE_FLAGS
            else refuse_register!(name)
            end
          end

          def read_control(name)
            case name
            when :rt11_12, :rt13_21, :rt22_23, :rt31_32, :rt33 then read_matrix(:rotation, CONTROL_REGISTERS[name])
            when :l11_12, :l13_21, :l22_23, :l31_32, :l33 then read_matrix(:light, CONTROL_REGISTERS[name] - 8)
            when :lr12, :lr3_lg1, :lg23, :lb12, :lb3 then read_matrix(:color, CONTROL_REGISTERS[name] - 16)
            when :trx, :try, :trz then @added[:translation][CONTROL_REGISTERS[name] - 5]
            when :rbk, :gbk, :bbk then @added[:background][CONTROL_REGISTERS[name] - 13]
            when :rfc, :gfc, :bfc then @added[:far_color][CONTROL_REGISTERS[name] - 21]
            when :ofx then @offset_x
            when :ofy then @offset_y
            when :h then signed(@h, 16) # sign-extended when read, though the chip uses it unsigned
            when :dqa then @dqa
            when :dqb then @dqb
            when :zsf3 then @zsf3
            when :zsf4 then @zsf4
            when :flag then @flags.anybits?(ERROR_BITS) ? @flags | (1 << 31) : @flags
            else refuse_register!(name)
            end
          end

          def refuse_register!(name)
            raise ArgumentError, "the model keeps no GTE register #{name.inspect}"
          end

          # A matrix's nine numbers go two to a register, row by row, and the ninth alone.
          def write_matrix(matrix, register, word)
            numbers = @matrices[matrix]
            low, high = halves(word)
            numbers[register * 2] = low
            numbers[(register * 2) + 1] = high if register < 4
          end

          def read_matrix(matrix, register)
            numbers = @matrices[matrix]
            register < 4 ? packed(numbers[register * 2], numbers[(register * 2) + 1]) : numbers[8]
          end

          # The matrix MVMVA works by when told the fourth one, which is no matrix at all (psx-spx,
          # "MVMVA Selectors"): made of the colour's red, IR0 and two numbers of the rotation
          # matrix.
          def garbage_matrix
            red = (@rgbc & 0xFF) << 4
            rotation = @matrices[:rotation]
            [-red, red, @ir[0], rotation[2], rotation[2], rotation[2], rotation[4], rotation[4], rotation[4]]
          end

          # A row of #mvmva with the far colour as its translation, which the chip does wrongly: the
          # far colour and the first product set flags and are lost, and the sum left is that of the
          # other two. psx-spx says they are lost; which flags they still set, and that their sum is
          # cut to 32 bits before IR's limits, rest on Beetle PSX.
          def far_color_row(row, color, products, shift)
            lost = sum_row(row, color << 12, products.first(1))
            saturate(signed(lost >> shift, 32), -0x8000, 0x7FFF, IR_SATURATED[row])
            sum_row(row, 0, products.drop(1))
          end

          # One row's sum: +start+ and each of +products+ added in turn, each addition checked
          # against the 44 bits the chip adds in, and wrapped to them. psx-spx gives the 44 bits;
          # that each addition is checked and wrapped on its own rests on Beetle PSX.
          def sum_row(row, start, products)
            products.reduce(start) do |total, product|
              total += product
              flag(MAC_OVER[row]) if total >= (1 << 43)
              flag(MAC_UNDER[row]) if total < -(1 << 43)
              signed(total, 44)
            end
          end

          # The three sums kept in MAC1-3, shifted and cut to 32 bits, and in IR1-3 for the rows of
          # +held+, held to IR's limits.
          def keep_sums(sums, shift, lm, held)
            sums.each_with_index { |sum, row| @mac[row + 1] = signed(sum >> shift, 32) }
            held.each { |row| @ir[row + 1] = saturate(@mac[row + 1], lm ? 0 : -0x8000, 0x7FFF, IR_SATURATED[row]) }
          end

          # One point put on the screen (#rtps and #rtpt), returning H over its depth.
          def project(vector, sf, lm)
            shift = sf ? 12 : 0
            rotation = @matrices[:rotation]
            moved = @added[:translation]
            sums = Array.new(3) do |row|
              sum_row(row, moved[row] << 12, rotation[row * 3, 3].zip(vector).map { |number, part| number * part })
            end
            keep_sums(sums, shift, lm, 0...2)
            keep_depth_vector(sums[2], lm)
            push_depth(saturate(sums[2] >> 12, 0, 0xFFFF, SZ_SATURATED))
            quotient = divide(@h, @depths[3])
            x = keep_mac0(@offset_x + (@ir[1] * quotient)) >> 16
            y = keep_mac0(@offset_y + (@ir[2] * quotient)) >> 16
            push_screen_point(saturate(x, -0x400, 0x3FF, SX_SATURATED), saturate(y, -0x400, 0x3FF, SY_SATURATED))
            quotient
          end

          # IR3 as #rtps keeps it. Its flag is told by the depth itself, the sum less its 12 bits of
          # fraction whatever +sf+ is, against IR's limits with lm clear; IR3 is held by lm as ever.
          # That depth, which SZ3 holds too (#project), is shifted from the whole 44-bit sum.
          # psx-spx has MAC3 SAR 12, the 32 bits kept, which differs where +sf+ is off and the sum
          # passes them; this rests on Beetle PSX, against the page.
          def keep_depth_vector(sum, lm)
            depth = sum >> 12
            flag(IR_SATURATED[2]) unless depth.between?(-0x8000, 0x7FFF)
            @ir[3] = @mac[3].clamp(lm ? 0 : -0x8000, 0x7FFF)
          end

          def depth_cue(quotient)
            sum = keep_mac0(@dqb + (@dqa * quotient))
            @ir[0] = saturate(sum >> 12, 0, 0x1000, IR0_SATURATED)
          end

          def average_depth(scale, depths)
            @flags = 0
            sum = keep_mac0(scale * depths.sum)
            @otz = saturate(sum >> 12, 0, 0xFFFF, SZ_SATURATED)
          end

          # +value+ kept in MAC0's 32 bits, flagging what they cannot hold, and returned whole: what
          # is worked from it is held to limits of its own. So SX, SY, IR0 and OTZ come from the
          # whole sum, not from the 32 bits kept; psx-spx does not say which, and this rests on
          # Beetle PSX.
          def keep_mac0(value)
            flag(MAC0_OVER) if value > 0x7FFF_FFFF
            flag(MAC0_UNDER) if value < -0x8000_0000
            @mac[0] = signed(value, 32)
            value
          end

          # +value+ held between +low+ and +high+, setting flag +bit+ where it was outside them.
          def saturate(value, low, high, bit)
            flag(bit) unless value.between?(low, high)
            value.clamp(low, high)
          end

          def flag(bit) = @flags |= 1 << bit

          def push_depth(depth)
            @depths.shift
            @depths.push(depth)
          end

          def push_screen_point(x, y)
            @screen_points.shift
            @screen_points.push([x, y])
          end

          def signed(value, bits)
            half = 1 << (bits - 1)
            ((value + half) & ((1 << bits) - 1)) - half
          end

          def halves(word) = [signed(word, 16), signed(word >> 16, 16)]

          def packed(low, high) = (low & 0xFFFF) | ((high & 0xFFFF) << 16)
        end
      end
    end
  end
end
