# frozen_string_literal: true

module VBlank
  module DSL
    #--
    # The words that make a face of a place see-through, `transparency:`, `shows:` and
    # `shows_behind:`, as a `layer` takes them, read into the two shares of a mix
    # (IR::SeeThrough). Included by Place.
    #++
    module FaceSeeThrough # :nodoc:
      private

      # The shares, in sixteenths, [of the face, of what is behind it] that the words of a face ask
      # for, or nil for a solid one.
      def face_shares(transparency, shows, behind)
        return if transparency.nil? && shows.nil? && behind.nil?

        shares = transparency.nil? ? two_amount_shares(shows, behind) : one_amount_shares(transparency, shows || behind)
        shares unless shares == [IR::SeeThrough::STEPS, 0]
      end

      def one_amount_shares(transparency, other)
        refuse_transparency_with_face_shows!(other)
        amount = see_through_amount("transparency", transparency)
        far = round_up_to_one_step(IR::SeeThrough.floor_steps(amount), amount)
        [IR::SeeThrough::STEPS - far, far]
      end

      def two_amount_shares(shows, behind)
        refuse_unpaired_face_shows!(shows, behind)
        [["shows", shows], ["shows_behind", behind]].map do |word, given|
          amount = see_through_amount(word, given)
          round_up_to_one_step(IR::SeeThrough.nearest_steps(amount), amount)
        end
      end

      # +steps+, but one where an +amount+ above nought rounds to none: a face a little see-through
      # is not taken as a solid one, or as one not seen. A console that cannot mix by that little
      # refuses it.
      def round_up_to_one_step(steps, amount) = amount.positive? ? [steps, 1].max : steps

      def see_through_amount(word, amount)
        fixed = DSL::Value.fixed_number(amount)
        return fixed if fixed && (0..100).cover?(fixed)

        refuse_amount_worked_out!(word, amount)
        refuse_amount_not_percent!(word, amount)
      end

      def refuse_amount_worked_out!(word, amount)
        return unless DSL::Value.fixed_number(amount).nil? && (amount.is_a?(DSL::Value) || amount.is_a?(Symbol))

        raise ArgumentError, "place :#{@name} has #{@face_label} with a #{word}: that the game works out. This " \
                             "build does not make an amount that changes yet. To fix this, give a number."
      end

      def refuse_amount_not_percent!(word, amount)
        raise ArgumentError, "place :#{@name} has #{@face_label} with #{word}: #{shortened(amount)}. An amount is " \
                             "a whole number from 0 to 100. To fix this, give a number in that range."
      end

      def refuse_transparency_with_face_shows!(other)
        return if other.nil?

        raise ArgumentError, "place :#{@name} has #{@face_label} with transparency: and shows: or " \
                             "shows_behind:. They are two ways to set one thing. To fix this, use transparency: " \
                             "alone, or use shows: and shows_behind: together."
      end

      def refuse_unpaired_face_shows!(shows, behind)
        return unless shows.nil? || behind.nil?

        given, missing = shows.nil? ? %w[shows_behind shows] : %w[shows shows_behind]
        raise ArgumentError, "place :#{@name} has #{@face_label} with #{given}: but no #{missing}:. shows: is how " \
                             "much of the face shows, and shows_behind: is how much of what is behind it shows. " \
                             "To fix this, give both. If they add to 100, transparency: alone sets the same thing."
      end

      def refuse_see_through_picture!(shares)
        return unless shares

        raise ArgumentError, "place :#{@name} has #{@face_label} that is see-through and shows a picture. This " \
                             "build does not make a see-through picture yet. To fix this, give the face color:, " \
                             "or remove transparency:, shows: and shows_behind:."
      end
    end
  end
end
