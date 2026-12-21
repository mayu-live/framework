# frozen_string_literal: true

#
# Copyright Andrés Alin <andreas.alin@gmail.com>
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

require "prometheus/client"

module Mayu
  module Metrics
    # A summary that is observed for every render of every component. The
    # regular one builds and validates its label sets again each time. This one
    # builds them once per set of labels, which is as many as it stores values
    # for. They are frozen, so the store can use them as keys without copying.
    class ComponentSummary < Prometheus::Client::Summary
      def observe(value, labels: {})
        count_labels, sum_labels = label_sets_for(labels)

        @store.synchronize do
          @store.increment(labels: count_labels, by: 1)
          @store.increment(labels: sum_labels, by: value)
        end
      end

      private

      def label_sets_for(labels)
        @label_sets ||= {}
        @label_sets[labels] ||=
          begin
            base = label_set_for(labels)
            %w[count sum].map { base.merge(quantile: it).freeze }.freeze
          end
      end
    end
  end
end
