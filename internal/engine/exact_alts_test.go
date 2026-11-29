package engine

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/SurTeam/TSInputMethod/internal/dictionary"
	"github.com/SurTeam/TSInputMethod/internal/pinyin"
)

func iceEngineDict(t *testing.T) *dictionary.Dictionary {
	t.Helper()
	path := filepath.Join("..", "..", "data", "dicts", "rime-ice.tsdict")
	if _, err := os.Stat(path); err != nil {
		path = filepath.Join("data", "dicts", "rime-ice.tsdict")
	}
	dict, err := dictionary.LoadFile(path)
	if err != nil {
		t.Skip(err)
	}
	return dict
}

func engineHas(cands []Candidate, want string) bool {
	for _, cand := range cands {
		if cand.Text == want {
			return true
		}
	}
	return false
}

func TestEngineExactFullCodeKeepsSameSyllableAlternatives(t *testing.T) {
	eng := NewPinyinEngine(iceEngineDict(t))
	eng.SetScheme(pinyin.SchemeXiaohe)
	cands, err := eng.Decode("tsyi")
	if err != nil {
		t.Fatal(err)
	}
	if len(cands) == 0 || cands[0].Text != "同意" {
		t.Fatalf("top = %#v", cands)
	}
	for _, want := range []string{"统一", "同一", "同义", "通译"} {
		if !engineHas(cands, want) {
			t.Fatalf("missing %s: %#v", want, cands)
		}
	}
	seenLower := false
	for _, cand := range cands {
		n := len(cand.Syllables)
		if n == 2 && !cand.Incomplete {
			if seenLower {
				t.Fatalf("same-coverage exacts are not contiguous: %#v", cands)
			}
			continue
		}
		if n < 2 && !cand.Incomplete {
			seenLower = true
		}
	}
}

func TestEngineCoverageFirstExactGroupBeforeSingles(t *testing.T) {
	eng := NewPinyinEngine(iceEngineDict(t))
	eng.SetScheme(pinyin.SchemeXiaohe)
	cands, err := eng.Decode("nihc")
	if err != nil {
		t.Fatal(err)
	}
	if len(cands) == 0 || cands[0].Text != "你好" {
		t.Fatalf("top = %#v", cands)
	}
	if !engineHas(cands, "你") {
		t.Fatalf("missing 你: %#v", cands)
	}
	firstSingle := -1
	lastExact2 := -1
	for i, cand := range cands {
		if !cand.Incomplete && len(cand.Syllables) == 2 {
			lastExact2 = i
		}
		if !cand.Incomplete && len(cand.Syllables) == 1 && firstSingle < 0 {
			firstSingle = i
		}
	}
	if firstSingle < 0 || lastExact2 < 0 {
		t.Fatalf("missing exact/single groups: %#v", cands)
	}
	if lastExact2 > firstSingle {
		t.Fatalf("exact coverage group split by singles: %#v", cands)
	}
}

func TestEngineQiyrSurfacesQiSinglesAndContiguousExacts(t *testing.T) {
	eng := NewPinyinEngine(iceEngineDict(t))
	eng.SetScheme(pinyin.SchemeXiaohe)
	cands, err := eng.Decode("qiyr")
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{"起源", "启", "旗", "欺"} {
		if !engineHas(cands, want) {
			t.Fatalf("qiyr missing %s", want)
		}
	}
	firstSingle := -1
	lastExact2 := -1
	for i, cand := range cands {
		if !cand.Incomplete && len(cand.Syllables) == 2 {
			lastExact2 = i
		}
		if !cand.Incomplete && len(cand.Syllables) == 1 && firstSingle < 0 {
			firstSingle = i
		}
	}
	if firstSingle < 0 || lastExact2 < 0 || lastExact2 > firstSingle {
		t.Fatalf("exact/single group ordering broken: firstSingle=%d lastExact2=%d", firstSingle, lastExact2)
	}
}

func TestEngineDenseMultiSyllableRetainsManySingles(t *testing.T) {
	eng := NewPinyinEngine(iceEngineDict(t))
	eng.SetScheme(pinyin.SchemeXiaohe)
	singleY, err := eng.Decode("yi")
	if err != nil {
		t.Fatal(err)
	}
	twoSyl, err := eng.Decode("yivi")
	if err != nil {
		t.Fatal(err)
	}
	if len(singleY) < 120 {
		t.Fatalf("expected >=120 single yi candidates, got %d", len(singleY))
	}
	for i := 0; i < 96 && i < len(singleY); i++ {
		if !engineHas(twoSyl, singleY[i].Text) {
			t.Fatalf("yivi dropped yi candidate #%d (%s)", i, singleY[i].Text)
		}
	}
}

func TestEngineDecodePageReachesRareEntriesAndMultiPathMonotonic(t *testing.T) {
	eng := NewPinyinEngine(iceEngineDict(t))
	eng.SetScheme(pinyin.SchemeXiaohe)
	all := make([]Candidate, 0, 650)
	seen := map[string]struct{}{}
	offset := 0
	for {
		batch, more, err := eng.DecodePage("qiyr", "", offset, 72)
		if err != nil {
			t.Fatal(err)
		}
		for _, cand := range batch {
			if _, dup := seen[cand.Text]; dup {
				t.Fatalf("duplicate in DecodePage qiyr: %s", cand.Text)
			}
			seen[cand.Text] = struct{}{}
			all = append(all, cand)
		}
		if !more {
			break
		}
		offset += 72
	}
	if len(all) < 500 {
		t.Fatalf("expected >=500 candidates for qiyr, got %d", len(all))
	}
	if !engineHas(all, "䔾") {
		t.Fatalf("DecodePage qiyr missing rare char 䔾")
	}
	b0, more0, err := eng.DecodePage("dvyr", "", 0, 72)
	if err != nil {
		t.Fatal(err)
	}
	b1, _, err := eng.DecodePage("dvyr", "", 72, 72)
	if err != nil {
		t.Fatal(err)
	}
	if !more0 || len(b0) != 72 || len(b1) == 0 {
		t.Fatalf("unexpected dvyr batches: len0=%d more0=%v len1=%d", len(b0), more0, len(b1))
	}
	seenMulti := map[string]struct{}{}
	for _, cand := range b0 {
		seenMulti[cand.Text] = struct{}{}
	}
	for _, cand := range b1 {
		if _, dup := seenMulti[cand.Text]; dup {
			t.Fatalf("dvyr batch overlap: %s", cand.Text)
		}
	}
}
