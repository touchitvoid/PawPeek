package main

import (
	"bufio"
	"bytes"
	"encoding/json"
	"io"
	"math"
	"strings"
	"time"
)

type tokenCounts struct {
	Input  *int64 `json:"input_tokens"`
	Cached *int64 `json:"cached_input_tokens"`
	Output *int64 `json:"output_tokens"`
	Total  *int64 `json:"total_tokens"`
}

type usageEvent struct {
	Timestamp time.Time
	Type      string
	Payload   struct {
		Type        string
		Thread      *string `json:"thread_id"`
		Turn        *string `json:"turn_id"`
		Response    *string `json:"response_id"`
		Window      *int64  `json:"model_context_window"`
		Usage       *tokenCounts
		TurnUsage   *tokenCounts `json:"turn_token_usage"`
		ThreadUsage *tokenCounts `json:"thread_token_usage"`
		Info        *struct {
			Last   *tokenCounts `json:"last_token_usage"`
			Total  *tokenCounts `json:"total_token_usage"`
			Window *int64       `json:"model_context_window"`
		}
		Started    *int64  `json:"started_at_ms"`
		Completed  *int64  `json:"completed_at_ms"`
		Duration   float64 `json:"duration_ms"`
		FirstToken *int64  `json:"time_to_first_token_ms"`
		Item       struct {
			ID, Type, Phase string
			Content         []struct{ Type, Text string }
		}
	}
}

// Only these metrics and turn state cross the page bridge.
type usageStats struct {
	TurnActive    bool     `json:"turnActive,omitempty"`
	TPS           *float64 `json:"tps,omitempty"`
	SwarmTPS      *float64 `json:"swarmTps,omitempty"`
	TPSFromSwarm  int      `json:"tpsFromSwarm,omitempty"`
	FirstReply    *int64   `json:"firstReplyMs,omitempty"`
	FirstToken    *int64   `json:"firstTokenMs,omitempty"`
	Cache         *float64 `json:"cache,omitempty"`
	Context       *float64 `json:"context,omitempty"`
	ContextTokens *int64   `json:"contextTokens,omitempty"`
	Window        *int64   `json:"window,omitempty"`
	SessionTokens *int64   `json:"sessionTokens,omitempty"`
	Input         *int64   `json:"input,omitempty"`
	Output        *int64   `json:"output,omitempty"`
	Turns         *int64   `json:"turns,omitempty"`
	Compactions   *int64   `json:"compactions,omitempty"`
}

type usage struct {
	usageStats
	start              time.Time
	turn, lastResponse *string
	hasTurnUsage       bool
	previousOutput     *int64
	seenTurns          map[string]struct{}
}

func (u *usage) updateContext() {
	u.Context = nil
	if u.ContextTokens != nil && *u.ContextTokens >= 0 && u.Window != nil && *u.Window > 0 {
		ratio := float64(*u.ContextTokens) / float64(*u.Window)
		u.Context = &ratio
	}
}

func (u *usage) read(line []byte, thread string, countsOnly bool) {
	head := line[:min(220, len(line))]
	// A compacted record can contain megabytes of replacement history.
	if bytes.Contains(head, []byte(`"compacted"`)) {
		_, value, _ := bytes.Cut(head, []byte(`"type"`))
		if bytes.HasPrefix(bytes.TrimLeft(value, ": \t"), []byte(`"compacted"`)) {
			*u.Compactions++
			return
		}
	}
	if countsOnly && !bytes.Contains(head, []byte(`"task_started"`)) {
		return
	}
	if !bytes.Contains(head, []byte(`"token_usage_record"`)) && !bytes.Contains(head, []byte(`"event_msg"`)) {
		return
	}
	var event usageEvent
	if json.Unmarshal(line, &event) != nil || event.Timestamp.IsZero() {
		return
	}
	p, stamp := &event.Payload, event.Timestamp
	if p.Thread != nil && *p.Thread != thread {
		return
	}
	if countsOnly && (event.Type != "event_msg" || p.Type != "task_started") {
		return
	}
	sameTurn := u.turn != nil && p.Turn != nil && *u.turn == *p.Turn
	var current, total *tokenCounts
	switch event.Type {
	case "token_usage_record":
		if p.Thread == nil || (u.turn != nil && !sameTurn) ||
			(p.Response != nil && u.lastResponse != nil && *p.Response == *u.lastResponse) ||
			p.Usage == nil || p.TurnUsage == nil || p.TurnUsage.Output == nil || *p.TurnUsage.Output < 0 {
			return
		}
		u.lastResponse, u.hasTurnUsage = p.Response, true
		u.Output = p.TurnUsage.Output
		current, total = p.Usage, p.ThreadUsage
		u.previousOutput = nil
		if total != nil {
			u.previousOutput = total.Output
		}
	case "event_msg":
		if p.Type == "task_started" {
			if p.Turn == nil || *p.Turn == "" {
				*u.Turns++
			} else if _, seen := u.seenTurns[*p.Turn]; !seen {
				u.seenTurns[*p.Turn] = struct{}{}
				*u.Turns++
			}
			if countsOnly || sameTurn {
				return
			}
			// Keep the previous request and cumulative count to reject delayed mirrors.
			u.TPS, u.FirstReply, u.FirstToken, u.Output = nil, nil, nil, new(int64)
			u.start, u.turn, u.lastResponse, u.hasTurnUsage = stamp, p.Turn, nil, false
			u.TurnActive = true
			if p.Window != nil {
				u.Window = p.Window
				u.updateContext()
			}
			return
		}
		if p.Turn != nil && u.turn != nil && !sameTurn {
			return
		}
		switch p.Type {
		case "item_completed":
			item := &p.Item
			if u.FirstReply != nil || u.start.IsZero() || !sameTurn || p.Thread == nil ||
				item.Type != "AgentMessage" || (item.Phase != "commentary" && item.Phase != "final_answer") ||
				strings.HasPrefix(item.ID, "call_") || p.Started == nil ||
				(p.Completed != nil && *p.Started > *p.Completed) || *p.Started > stamp.Round(time.Millisecond).UnixMilli() {
				return
			}
			elapsed := *p.Started - u.start.Round(time.Millisecond).UnixMilli()
			for _, part := range item.Content {
				if elapsed >= 0 && part.Type == "Text" && strings.TrimSpace(part.Text) != "" {
					u.FirstReply = &elapsed
					break
				}
			}
			return
		case "task_complete", "turn_aborted", "task_aborted":
			if u.start.IsZero() {
				return
			}
			seconds := p.Duration / 1000
			if seconds <= 0 {
				seconds = stamp.Sub(u.start).Seconds()
			}
			if p.FirstToken != nil && *p.FirstToken >= 0 && float64(*p.FirstToken) <= math.Round(seconds*1000) {
				u.FirstToken = p.FirstToken
			}
			if u.Output != nil && seconds > 0 {
				speed := float64(*u.Output) / seconds
				if !math.IsInf(speed, 0) {
					u.TPS = &speed
				}
			}
			u.start = time.Time{}
			u.TurnActive = false
			return
		case "token_count":
			if p.Info == nil || p.Info.Last == nil {
				return
			}
			total = p.Info.Total
			repeated := false
			if total != nil && total.Output != nil {
				repeated = u.previousOutput != nil && *total.Output <= *u.previousOutput
				if u.hasTurnUsage || !repeated {
					u.previousOutput = total.Output
				}
			} else if total != nil && total.Total != nil && u.SessionTokens != nil {
				repeated = *total.Total == *u.SessionTokens
			}
			if !u.hasTurnUsage && !repeated {
				current = p.Info.Last
				if count := current.Output; !u.start.IsZero() && count != nil && *count >= 0 &&
					u.Output != nil && *count <= math.MaxInt64-*u.Output {
					sum := *u.Output + *count
					u.Output = &sum
				}
			}
			if limit := p.Info.Window; (u.Window == nil || current != nil) && limit != nil && *limit > 0 {
				u.Window = limit
				u.updateContext()
			}
		default:
			return
		}
	default:
		return
	}
	// A post-tool mirror advances elapsed time even when the count is unchanged.
	if !u.start.IsZero() && u.Output != nil && *u.Output > 0 && stamp.After(u.start) {
		speed := float64(*u.Output) / stamp.Sub(u.start).Seconds()
		u.TPS = &speed
	}
	if current == nil {
		return
	}
	if total != nil && total.Total != nil && *total.Total >= 0 {
		u.SessionTokens = total.Total
	}
	u.Input, u.Cache = current.Input, nil
	if cached := current.Cached; u.Input != nil && *u.Input > 0 && cached != nil && *cached >= 0 && *cached <= *u.Input {
		ratio := float64(*cached) / float64(*u.Input)
		u.Cache = &ratio
	}
	u.ContextTokens = current.Total
	if count := current.Output; u.ContextTokens == nil && u.Input != nil && *u.Input >= 0 &&
		count != nil && *count >= 0 && *count <= math.MaxInt64-*u.Input {
		sum := *u.Input + *count
		u.ContextTokens = &sum
	}
	u.updateContext()
}

const logChunk = 256 << 10
const maxLogLine = 2_000_000

// Include one measurement before the last task, even across block boundaries.
func usageOffset(file io.ReaderAt, end int64) (int64, error) {
	record := []byte(`"type":"token_usage_record"`)
	buf := make([]byte, min(end, logChunk+int64(len(record))))
	foundTask, foundUsage := false, false
	for cursor := end; cursor > 0; {
		cursor = max(0, cursor-logChunk)
		block := buf[:min(int64(len(buf)), end-cursor)]
		if _, err := file.ReadAt(block, cursor); err != nil {
			return 0, err
		}
		if !foundTask {
			index := bytes.LastIndex(block, []byte(`"type":"task_started"`))
			if index < 0 {
				continue
			}
			foundTask, block = true, block[:index]
			end = cursor + int64(index)
		}
		if !foundUsage {
			index := bytes.LastIndex(block, record)
			if index < 0 {
				index = bytes.LastIndex(block, []byte(`"type":"token_count"`))
			}
			if index < 0 {
				continue
			}
			foundUsage, block = true, block[:index]
			end = cursor + int64(index)
		}
		if index := bytes.LastIndexByte(block, '\n'); index >= 0 {
			return cursor + int64(index+1), nil
		}
	}
	return 0, nil
}

type usageLog struct {
	usage
	usageFrom int64
	offset    int64
	pending   []byte
	oversized bool
}

func (l *usageLog) advance(file io.ReaderAt, end int64, thread string) error {
	if l.seenTurns == nil {
		l.seenTurns = make(map[string]struct{})
		l.Turns, l.Compactions = new(int64), new(int64)
	}
	if end == l.offset {
		return nil
	}
	reader := bufio.NewReaderSize(io.NewSectionReader(file, l.offset, end-l.offset), int(min(logChunk, end-l.offset)))
	for l.offset < end {
		part, err := reader.ReadSlice('\n')
		if err != nil && err != bufio.ErrBufferFull && err != io.EOF {
			return err
		}
		if len(part) == 0 {
			return io.ErrUnexpectedEOF
		}
		l.offset += int64(len(part))
		if err == nil {
			part = part[:len(part)-1]
		}
		if len(l.pending)+len(part) >= maxLogLine {
			l.oversized = true
		}
		if l.oversized {
			part = l.pending[:min(220, len(l.pending))]
		} else if err != nil || len(l.pending) != 0 {
			l.pending = append(l.pending, part...)
			part = l.pending
		}
		if err == nil {
			l.usage.read(part, thread, l.offset <= l.usageFrom)
			l.pending, l.oversized = nil, false
		}
	}
	return nil
}
