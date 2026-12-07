package engine

import (
	"os"
	"testing"

	"github.com/SurTeam/TSInputMethod/internal/dictionary"
	"github.com/SurTeam/TSInputMethod/internal/pinyin"
)

func TestPinyinEngineXiaoheScheme(t *testing.T) {
	eng := NewPinyinEngine(testDict())
	eng.SetScheme(pinyin.SchemeXiaohe)
	cands, err := eng.Decode("nihc")
	if err != nil {
		t.Fatalf("Decode: %v", err)
	}
	if len(cands) == 0 || cands[0].Text != "你好" {
		t.Fatalf("xiaohe engine decode = %#v", cands)
	}
}

func TestPinyinEngineDefaultIsXiaohe(t *testing.T) {
	_ = os.Unsetenv("TSIME_SCHEME")
	eng := NewPinyinEngine(testDict())
	if eng.Scheme() != pinyin.SchemeXiaohe {
		t.Fatalf("default scheme = %s", eng.Scheme())
	}
	cands, err := eng.Decode("nihc")
	if err != nil || len(cands) == 0 || cands[0].Text != "你好" {
		t.Fatalf("default xiaohe path broken: %#v err=%v", cands, err)
	}
}

func TestPinyinEngineQuanpinOverride(t *testing.T) {
	eng := NewPinyinEngine(testDict())
	eng.SetScheme(pinyin.SchemeQuanpin)
	cands, err := eng.Decode("nihao")
	if err != nil || len(cands) == 0 || cands[0].Text != "你好" {
		t.Fatalf("quanpin path broken: %#v err=%v", cands, err)
	}
}

func TestPinyinEngineXiaoheRejectsQuanpinFallback(t *testing.T) {
	dict := dictionary.FromEntries([]dictionary.Entry{
		{Text: "身份", Syllables: []string{"shen", "fen"}, Weight: 9000},
		{Text: "身", Syllables: []string{"shen"}, Weight: 5000},
		{Text: "分", Syllables: []string{"fen"}, Weight: 8000},
	})
	eng := NewPinyinEngine(dict)
	eng.SetScheme(pinyin.SchemeXiaohe)

	for _, invalid := range []string{"fe", "fen"} {
		cands, err := eng.Decode(invalid)
		if err != nil {
			t.Fatalf("Decode(%q): %v", invalid, err)
		}
		if len(cands) != 0 {
			t.Fatalf("Decode(%q) leaked quanpin candidates: %#v", invalid, cands)
		}
		paged, hasMore, err := eng.DecodePage(invalid, "", 0, 16)
		if err != nil {
			t.Fatalf("DecodePage(%q): %v", invalid, err)
		}
		if len(paged) != 0 || hasMore {
			t.Fatalf("DecodePage(%q) leaked quanpin candidates: %#v hasMore=%v", invalid, paged, hasMore)
		}
	}

	cands, err := eng.Decode("uffen")
	if err != nil {
		t.Fatalf("Decode(uffen): %v", err)
	}
	for _, cand := range cands {
		if cand.Text == "身份" {
			t.Fatalf("uffen leaked quanpin prefix match: %#v", cands)
		}
	}
	if len(cands) == 0 || cands[0].Text != "身" {
		t.Fatalf("uffen should only match valid prefix shen, got %#v", cands)
	}
}
