# frozen_string_literal: true

module Mongory
  module Utils
    # Formats and prints structured explain_tree and trace_tree Hash structures.
    module TreeRenderer
      STATUS_LABELS = {
        'pass' => 'Matched',
        'fail' => 'Mismatch',
        'skip' => 'Skipped'
      }.freeze

      COLOR_STATUS_LABELS = {
        'pass' => "\e[30;42mMatched\e[0m",
        'fail' => "\e[30;41mMismatch\e[0m",
        'skip' => "\e[30;43mSkipped\e[0m"
      }.freeze

      module_function

      # Formats a structured explain_tree Hash into a human-readable tree String.
      #
      # @param node [Hash, nil] root explain_tree node
      # @return [String] formatted explain tree
      def format_explain(node)
        return '' unless node

        lines = []
        collect_explain_lines(node, '', is_last: true, is_root: true, lines: lines)
        lines.join("\n")
      end

      # Prints a structured explain_tree Hash to STDOUT.
      #
      # @param node [Hash] root explain_tree node
      # @return [void]
      def print_explain(node)
        return unless node

        puts format_explain(node)
        nil
      end

      # Formats a structured trace_tree Hash into a human-readable trace String.
      #
      # @param node [Hash, nil] root trace_tree node
      # @param colorful [Boolean] whether to colorize status labels
      # @return [String] formatted trace tree
      def format_trace(node, colorful: true)
        return '' unless node

        lines = []
        collect_trace_lines(node, 0, colorful: colorful, lines: lines)
        lines.join("\n")
      end

      # Prints a structured trace_tree Hash to STDOUT.
      #
      # @param node [Hash] root trace_tree node
      # @param level [Integer] indentation depth
      # @param colorful [Boolean] whether to colorize status labels
      # @return [void]
      def print_trace(node, level = 0, colorful: true)
        return unless node

        lines = []
        collect_trace_lines(node, level, colorful: colorful, lines: lines)
        puts lines.join("\n")
        nil
      end

      def collect_explain_lines(node, prefix, is_last:, is_root:, lines:)
        connector = explain_connector(is_root: is_root, is_last: is_last)
        lines << "#{prefix}#{connector}#{node[:label]}"

        children = node[:children] || []
        next_prefix = explain_next_prefix(prefix, is_root: is_root, is_last: is_last)
        last_index = children.length - 1
        children.each_with_index do |child, index|
          collect_explain_lines(child, next_prefix, is_last: index == last_index, is_root: false, lines: lines)
        end
      end

      def collect_trace_lines(node, level, colorful:, lines:)
        indent = '  ' * level
        lines << "#{indent}#{trace_line(node, colorful: colorful)}"
        (node[:children] || []).each do |child|
          collect_trace_lines(child, level + 1, colorful: colorful, lines: lines)
        end
      end

      def explain_connector(is_root:, is_last:)
        return '' if is_root

        is_last ? '└─ ' : '├─ '
      end

      def explain_next_prefix(prefix, is_root:, is_last:)
        return prefix if is_root

        "#{prefix}#{is_last ? '   ' : '│  '}"
      end

      def trace_line(node, colorful: true)
        status = node[:status].to_s
        labels = colorful ? COLOR_STATUS_LABELS : STATUS_LABELS
        res_label = labels.fetch(status, status)
        label = node[:label]
        return "[#{res_label}] #{label}" if status == 'skip'

        value_text = node.key?(:value_text) ? node[:value_text] : format_value(node)
        "[#{res_label}] #{label} | value=#{value_text}"
      end

      def format_value(node)
        return '<missing>' unless node.key?(:value)

        node[:value].inspect
      end
    end
  end
end
