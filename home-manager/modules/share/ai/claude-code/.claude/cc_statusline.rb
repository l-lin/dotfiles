#!/usr/bin/env ruby
#
# Generate claude-code statusline.
#
#   ┌────────────────────────────────────────────────────┐
#   │ <context> <cost>                           <model> │  line 1
#   │ <cwd>                                     <branch> │  line 2
#   │ <skills: name, name, ...>                          │  line 3, only when skills were invoked
#   └────────────────────────────────────────────────────┘
#
# Nerd Font icons are \u escapes, as some editors and tools drop private-use glyphs.
#
# Input fields used (stdin JSON):
#
# ```json
# {
#   "cwd": "/current/working/directory",
#   "transcript_path": "/path/to/transcript.jsonl",
#   "model": { "id": "claude-opus-4-1" },
#   "context_window": { "total_input_tokens": 45000, "used_percentage": 22 },
#   "cost": { "total_cost_usd": 0.12 }
# }
# ```
# src: https://code.claude.com/docs/en/statusline#available-data
#
# Claude Code gives the terminal width in COLUMNS. Lines wider than COLUMNS - 4 are cut with "…".
#

require('json')

RED = "\e[31m"
GREY = "\e[38;5;248m"
ORANGE = "\e[33m"
RESET = "\e[0m"

SKILL_META_PREFIX = 'Base directory for this skill:'

Segment = Struct.new(:text, :color) do
  # no endless def: Claude Code can run this with macOS system Ruby 2.6
  def to_s
    "#{color}#{text}#{RESET}"
  end
end

def context_segment(tokens, percentage)
  formatted = tokens >= 1000 ? "#{tokens / 1000}K" : tokens.to_s
  color =
    if tokens < 100_000 then GREY
    elsif tokens < 300_000 then ORANGE
    else RED
    end
  Segment.new("\uEB6D #{formatted}(#{percentage}%)", color)
end

def cost_segment(total_cost_usd)
  color =
    if total_cost_usd < 1 then GREY
    elsif total_cost_usd < 3 then ORANGE
    else RED
    end
  Segment.new("\uEFCA $%.2f" % total_cost_usd, color)
end

def git_branch(cwd)
  branch = IO.popen(['git', '-C', cwd, 'branch', '--show-current'], err: File::NULL, &:read).strip
  branch.empty? ? nil : branch
rescue SystemCallError
  nil
end

# Two transcript shapes record a skill invocation:
#
#   model call : assistant tool_use { name: "Skill", input: { skill: "plugin:name" } }
#   user /name : user text "Base directory for this skill: /…/skills/name"
#
# Plugin prefix is dropped so both shapes give the same name.
def invoked_skills(transcript_path)
  return [] unless transcript_path && File.exist?(transcript_path)

  skills = []
  File.foreach(transcript_path) do |line|
    # skip JSON.parse on most lines, transcripts can be many MB
    next unless line.include?('"Skill"') || line.include?(SKILL_META_PREFIX)

    entry = JSON.parse(line)
    next if entry['isSidechain']

    content = entry.dig('message', 'content')
    next unless content.is_a?(Array)

    content.each do |item|
      if item['type'] == 'tool_use' && item['name'] == 'Skill'
        skills << item.dig('input', 'skill').to_s.split(':').last
      elsif item['type'] == 'text' && item['text'].to_s.start_with?(SKILL_META_PREFIX)
        skills << File.basename(item['text'].lines.first.delete_prefix(SKILL_META_PREFIX).strip)
      end
    end
  rescue JSON::ParserError
    next
  end
  skills.compact.reject(&:empty?).uniq
end

def truncate(text, max)
  return '' if max <= 0

  text.length > max ? "#{text[0, max - 1]}…" : text
end

# left stays whole, right is cut first, so cwd and cost stay visible
def two_sided_line(left, right, width)
  left_text = left.map(&:text).join(' ')
  return left.join(' ') if right.nil?

  right_max = width - left_text.length - 1
  return left.join(' ') if right_max < 2

  right_text = truncate(right.text, right_max)
  gap = ' ' * (width - left_text.length - right_text.length)
  "#{left.join(' ')}#{gap}#{Segment.new(right_text, right.color)}"
end

begin
  data = JSON.parse(STDIN.read)

  width = (ENV['COLUMNS'] || 80).to_i - 4
  cwd = data['cwd']

  tokens = data.dig('context_window', 'total_input_tokens') || 0
  percentage = data.dig('context_window', 'used_percentage') || 0
  total_cost_usd = data.dig('cost', 'total_cost_usd') || 0.0
  model_id = data.dig('model', 'id') || 'unknown'
  branch = git_branch(cwd)
  skills = invoked_skills(data['transcript_path'])

  lines = [
    two_sided_line([context_segment(tokens, percentage), cost_segment(total_cost_usd)],
                   Segment.new("\u{F06A9} #{model_id}", GREY), width),
    two_sided_line([Segment.new("\uE5FE #{File.basename(cwd)}", GREY)],
                   branch && Segment.new("\uE0A0 #{branch}", GREY), width)
  ]
  lines << Segment.new(truncate("\uEF01 #{skills.join(', ')}", width), GREY).to_s unless skills.empty?

  puts(lines.map { |line| "#{RESET}#{line}" })
rescue StandardError => e
  puts "#{RESET}#{RED}ERROR: #{e.message}#{RESET}"
end
