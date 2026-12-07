package session

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/SurTeam/TSInputMethod/internal/dictionary"
	"github.com/SurTeam/TSInputMethod/internal/engine"
	"github.com/SurTeam/TSInputMethod/internal/pinyin"
	imev1 "github.com/SurTeam/TSInputMethod/proto/ime/v1"
)

func TestFlypyProgressiveNihcWithRealDict(t *testing.T) {
	path := filepath.Join("..", "..", "data", "dicts", "rime-ice.tsdict")
	if _, err := os.Stat(path); err != nil {
		path = filepath.Join("data", "dicts", "rime-ice.tsdict")
	}
	dict, err := dictionary.LoadFile(path)
	if err != nil {
		t.Skip(err)
	}
	eng := engine.NewPinyinEngine(dict)
	eng.SetScheme(pinyin.SchemeXiaohe)
	m := NewManager(eng)
	s := m.Open(imev1.InputMode_INPUT_MODE_CHINESE)
	var last *KeyResult
	for _, ch := range []string{"n", "i", "h", "c"} {
		last = s.HandleKey(&imev1.KeyEvent{KeyDown: true, Characters: ch})
		t.Logf("key=%s pre=%v n=%d top=%v", ch, last.Composition, candN(last), topText(last))
	}
	if last == nil || last.Composition == nil || last.Composition.Preedit != "nihc" {
		t.Fatalf("preedit=%v", last)
	}
	if topBareText(last) != "你好" {
		t.Fatalf("want 你好 top=%q candidates=%v", topBareText(last), candidateBareTexts(last))
	}
}

func TestFlypyQiyrPagingSoftConfirmQiyuanWithRealDict(t *testing.T) {
	eng := engine.NewPinyinEngine(loadIceDict(t))
	eng.SetScheme(pinyin.SchemeXiaohe)
	s := NewManager(eng).Open(imev1.InputMode_INPUT_MODE_CHINESE)
	res := typeKeys(s, "qiyr")
	if res == nil || res.Composition == nil || res.Composition.Preedit != "qiyr" {
		t.Fatalf("preedit=%#v", res)
	}
	qiIndex := -1
	for page := 0; page < 10; page++ {
		for i, text := range candidateBareTexts(res) {
			if text == "启" {
				qiIndex = i
				break
			}
		}
		if qiIndex >= 0 {
			break
		}
		res = s.HandleKey(&imev1.KeyEvent{KeyDown: true, Characters: "="})
	}
	if qiIndex < 0 {
		t.Fatalf("missing 启 across candidate pages for qiyr")
	}
	soft := s.HandleKey(&imev1.KeyEvent{KeyDown: true, Characters: string(rune('1' + qiIndex))})
	if soft.Commit != nil && soft.Commit.Text != "" {
		t.Fatalf("selecting 启 should soft-confirm, got commit %#v", soft.Commit)
	}
	if soft.Composition == nil || soft.Composition.Preedit != "启yr" {
		t.Fatalf("composition after 启 = %#v", soft.Composition)
	}
	yuanIndex := -1
	for page := 0; page < 5; page++ {
		for i, text := range candidateBareTexts(soft) {
			if text == "元" {
				yuanIndex = i
				break
			}
		}
		if yuanIndex >= 0 {
			break
		}
		soft = s.HandleKey(&imev1.KeyEvent{KeyDown: true, Characters: "="})
	}
	if yuanIndex < 0 {
		t.Fatalf("missing 元 after soft-confirming 启: %#v", candidateBareTexts(soft))
	}
	fin := s.HandleKey(&imev1.KeyEvent{KeyDown: true, Characters: string(rune('1' + yuanIndex))})
	if fin.Commit == nil || fin.Commit.Text != "启元" {
		t.Fatalf("final commit = %#v", fin.Commit)
	}
}

func TestFlypyLazyPagingReachesRareEntriesPastInitialBatch(t *testing.T) {
	eng := engine.NewPinyinEngine(loadIceDict(t))
	eng.SetScheme(pinyin.SchemeXiaohe)
	s := NewManager(eng).Open(imev1.InputMode_INPUT_MODE_CHINESE)
	res := typeKeys(s, "qiyr")
	initial := s.SnapshotCandidateTexts()
	if len(initial) == 0 || len(initial) > 80 {
		t.Fatalf("expected small initial batch, got %d", len(initial))
	}
	foundRare := false
	for step := 0; step < 50; step++ {
		for _, text := range candidateBareTexts(res) {
			if text == "䔾" {
				foundRare = true
				break
			}
		}
		if foundRare {
			break
		}
		prevPage := res.Candidates.Page
		res = s.HandleKey(&imev1.KeyEvent{KeyDown: true, Characters: "="})
		if res.Candidates.Page == prevPage {
			break
		}
	}
	if !foundRare {
		t.Fatalf("lazy paging failed to reach rare character 䔾 (loaded=%d)", len(s.SnapshotCandidateTexts()))
	}
	loaded := s.SnapshotCandidateTexts()
	for i := range initial {
		if loaded[i] != initial[i] {
			t.Fatalf("initial page candidate shifted at %d: %s vs %s", i, initial[i], loaded[i])
		}
	}
}

func TestFlypyShenFenJiaoYanWithRealDict(t *testing.T) {
	eng := engine.NewPinyinEngine(loadIceDict(t))
	eng.SetScheme(pinyin.SchemeXiaohe)
	s := NewManager(eng).Open(imev1.InputMode_INPUT_MODE_CHINESE)

	res := typeKeys(s, "ufffjnyj")
	if topBareText(res) != "身份" {
		t.Fatalf("ufffjnyj top=%q want 身份 candidates=%v", topBareText(res), candidateBareTexts(res))
	}
	soft := s.HandleKey(&imev1.KeyEvent{KeyDown: true, Characters: "1"})
	if soft.Commit != nil && soft.Commit.Text != "" {
		t.Fatalf("selecting 身份 should soft-confirm, got commit %#v", soft.Commit)
	}
	if soft.Composition == nil || soft.Composition.Preedit != "身份jnyj" {
		t.Fatalf("composition after 身份 = %#v", soft.Composition)
	}
	jiaoYanIndex := -1
	for i, text := range candidateBareTexts(soft) {
		if text == "校验" {
			jiaoYanIndex = i
			break
		}
	}
	if jiaoYanIndex < 0 {
		t.Fatalf("remaining jnyj missing 校验 candidates=%v", candidateBareTexts(soft))
	}
	fin := s.HandleKey(&imev1.KeyEvent{KeyDown: true, Characters: string(rune('1' + jiaoYanIndex))})
	if fin.Commit == nil || fin.Commit.Text != "身份校验" {
		t.Fatalf("final commit = %#v", fin.Commit)
	}
}

func candN(r *KeyResult) int {
	if r == nil || r.Candidates == nil {
		return 0
	}
	return len(r.Candidates.Candidates)
}

func topText(r *KeyResult) string {
	return topBareText(r)
}

func candTexts(r *KeyResult) []string {
	return candidateBareTexts(r)
}
