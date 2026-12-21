#!/usr/bin/env ruby -rbundler/setup
# frozen_string_literal: true

require "minitest/autorun"
require "prometheus/client"

require_relative "app_metrics"

class Mayu::Metrics::AppMetricsTest < Minitest::Test
  def test_registers_metrics_named_for_the_operation_they_measure
    registry = Prometheus::Client::Registry.new

    Mayu::Metrics::AppMetrics.setup(registry)

    assert_equal(
      %i[
        mayu_active_sessions
        mayu_callback_events_total
        mayu_callback_handler_duration_milliseconds
        mayu_callback_queue_duration_milliseconds
        mayu_client_command_apply_batches_total
        mayu_client_command_apply_commands_total
        mayu_client_command_apply_duration_milliseconds_total
        mayu_command_batch_commands_total
        mayu_command_batch_compressed_bytes_total
        mayu_command_batch_uncompressed_bytes_total
        mayu_command_batches_total
        mayu_component_mounts_total
        mayu_component_reconcile_duration_milliseconds
        mayu_component_render_duration_milliseconds
        mayu_navigations_total
        mayu_reconcile_continuations_total
        mayu_replace_children_ids_total
        mayu_session_pings_total
        mayu_session_starts_total
        mayu_session_timeouts_total
      ],
      registry.metrics.map(&:name).sort
    )
  end

  def test_component_summaries_record_the_same_values_as_regular_ones
    registry = Prometheus::Client::Registry.new
    metrics = Mayu::Metrics::AppMetrics.setup(registry, region: "arn")
    regular =
      registry.summary(:regular, docstring: "Regular", labels: %i[component region], preset_labels: {region: "arn"})

    [metrics.component_render_duration_ms, regular].each do |summary|
      summary.observe(1.5, labels: {component: "A"})
      summary.observe(2, labels: {component: "A"})
      summary.observe(4, labels: {component: "B"})
    end

    assert_equal(
      {"count" => 2.0, "sum" => 3.5},
      metrics.component_render_duration_ms.get(labels: {component: "A"})
    )
    assert_equal(regular.values, metrics.component_render_duration_ms.values)
  end

  def test_component_summaries_still_validate_labels
    metrics = Mayu::Metrics::AppMetrics.setup(Prometheus::Client::Registry.new)

    assert_raises(Prometheus::Client::LabelSetValidator::InvalidLabelSetError) do
      metrics.component_render_duration_ms.observe(1, labels: {nope: "A"})
    end
  end
end
