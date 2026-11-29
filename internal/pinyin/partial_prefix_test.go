package pinyin

import (
	"fmt"
	"testing"

	"github.com/SurTeam/TSInputMethod/internal/dictionary"
)

func TestDecodeQiyrAndQiyuanIncludeQiSinglesBeyond12(t *testing.T) {
	dec := NewDecoder(iceDict(t), 0)
	analyzed := AnalyzeInput(SchemeXiaohe, "qiyr")
	cands := dec.DecodeSyllables(analyzed.Syllables, analyzed.Remainder)
	for _, want := range []string{"启", "旗", "欺", "岂", "汽", "棋"} {
		if !candidateHas(cands, want) {
			t.Fatalf("xiaohe qiyr missing single %s", want)
		}
	}
	quanpin := dec.Decode("qiyuan")
	for _, want := range []string{"启", "旗", "欺"} {
		if !candidateHas(quanpin, want) {
			t.Fatalf("quanpin qiyuan missing single %s", want)
		}
	}
}

func TestPartialSingleCharsNotStarvedByManyExactWords(t *testing.T) {
	entries := make([]dictionary.Entry, 0, 160)
	for i := 0; i < 120; i++ {
		entries = append(entries, dictionary.Entry{
			Text:      fmt.Sprintf("词%03d", i),
			Syllables: []string{"qi", "yuan"},
			Weight:    uint32(10000 - i),
		})
	}
	for i := 0; i < 40; i++ {
		text := fmt.Sprintf("字%02d", i)
		if i == 12 {
			text = "启"
		}
		if i == 25 {
			text = "绮"
		}
		entries = append(entries, dictionary.Entry{
			Text:      text,
			Syllables: []string{"qi"},
			Weight:    uint32(5000 - i),
		})
	}
	dec := NewDecoder(dictionary.FromEntries(entries), 96)
	cands := dec.DecodeSyllables([]string{"qi", "yuan"}, "")
	if len(cands) > 96 {
		t.Fatalf("limit broken: %d", len(cands))
	}
	if !candidateHas(cands, "启") || !candidateHas(cands, "绮") {
		t.Fatalf("single chars beyond rank 12 missing: %#v", cands)
	}
}

func TestMultiSyllablePrefixRetainsEntriesBeyondOldCaps(t *testing.T) {
	entries := []dictionary.Entry{
		{Text: "启元居", Syllables: []string{"qi", "yuan", "ju"}, Weight: 9000},
	}
	for i := 0; i < 20; i++ {
		text := fmt.Sprintf("二字%02d", i)
		if i == 14 {
			text = "二字十五"
		}
		entries = append(entries, dictionary.Entry{
			Text:      text,
			Syllables: []string{"qi", "yuan"},
			Weight:    uint32(7000 - i),
		})
	}
	for i := 0; i < 20; i++ {
		text := fmt.Sprintf("单%02d", i)
		if i == 14 {
			text = "启"
		}
		entries = append(entries, dictionary.Entry{
			Text:      text,
			Syllables: []string{"qi"},
			Weight:    uint32(5000 - i),
		})
	}
	dec := NewDecoder(dictionary.FromEntries(entries), 96)
	cands := dec.DecodeSyllables([]string{"qi", "yuan", "ju"}, "")
	if !candidateHas(cands, "二字十五") {
		t.Fatalf("2-syllable prefix beyond old cap 10 missing")
	}
	if !candidateHas(cands, "启") {
		t.Fatalf("1-syllable prefix beyond old cap 12 missing")
	}
}

func TestDecodeSyllablesPageCoversAllRareCandidatesMonotonically(t *testing.T) {
	dec := NewDecoder(iceDict(t), 0)
	analyzed := AnalyzeInput(SchemeXiaohe, "qiyr")
	seen := map[string]struct{}{}
	all := make([]Candidate, 0, 650)
	offset := 0
	for {
		page, more := dec.DecodeSyllablesPage(analyzed.Syllables, analyzed.Remainder, offset, 72)
		for _, cand := range page {
			if _, dup := seen[cand.Text]; dup {
				t.Fatalf("duplicate candidate across pages: %s", cand.Text)
			}
			seen[cand.Text] = struct{}{}
			all = append(all, cand)
		}
		if !more {
			break
		}
		offset += 72
		if offset > 2000 {
			t.Fatalf("pagination did not terminate")
		}
	}
	if len(all) < 500 {
		t.Fatalf("expected all >500 qiyr candidates via paging, got %d", len(all))
	}
	for _, want := range []string{"启", "㗊", "䔾"} {
		if !candidateHas(all, want) {
			t.Fatalf("paged qiyr missing rare candidate %s", want)
		}
	}
}
