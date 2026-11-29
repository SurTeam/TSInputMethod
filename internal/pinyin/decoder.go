package pinyin

import (
	"sort"

	"github.com/SurTeam/TSInputMethod/internal/dictionary"
)

type Candidate struct {
	Text       string
	Comment    string
	Score      int32
	Syllables  []string
	Incomplete bool
	Composed   bool
}

type Decoder struct {
	dict      *dictionary.Dictionary
	user      *dictionary.UserDictionary
	segmenter *Segmenter
	limit     int
}

type latticeCell struct {
	text     string
	score    uint64
	segments int
}

func NewDecoder(dict *dictionary.Dictionary, limit int) *Decoder {
	if limit <= 0 {
		limit = 96
	}
	return &Decoder{
		dict:      dict,
		segmenter: NewSegmenter(nil),
		limit:     limit,
	}
}

func (d *Decoder) SetUserDictionary(user *dictionary.UserDictionary) {
	if d == nil {
		return
	}
	d.user = user
}

func (d *Decoder) lookupExact(syllables []string) []dictionary.Entry {
	if d == nil {
		return nil
	}
	var system []dictionary.Entry
	if d.dict != nil {
		system = d.dict.Lookup(syllables)
	}
	var user []dictionary.Entry
	if d.user != nil {
		user = d.user.Lookup(syllables)
	}
	return dictionary.MergeEntries(system, user)
}

func (d *Decoder) lookupPrefix(syllables []string, incomplete string, limit int) []dictionary.Entry {
	if d == nil {
		return nil
	}
	var system []dictionary.Entry
	if d.dict != nil {
		if limit > 0 {
			system = d.dict.LookupPrefixLimit(syllables, incomplete, limit)
		} else {
			system = d.dict.LookupPrefix(syllables, incomplete)
		}
	}
	var user []dictionary.Entry
	if d.user != nil {
		user = d.user.LookupPrefix(syllables, incomplete)
	}
	return dictionary.MergeEntries(system, user)
}

func (d *Decoder) Decode(input string) []Candidate {
	seen := d.collectInputCandidates(input, d.limit)
	if len(seen) == 0 {
		return nil
	}
	return d.finish(seen)
}

func (d *Decoder) DecodePage(input string, offset, limit int) ([]Candidate, bool) {
	if offset < 0 {
		offset = 0
	}
	if limit <= 0 {
		limit = d.limit
	}
	seen := d.collectInputCandidates(input, offset+limit+1)
	return sliceSortedCandidates(seen, offset, limit)
}

func (d *Decoder) collectInputCandidates(input string, prefixLimit int) map[string]Candidate {
	if d == nil || d.dict == nil || input == "" {
		return nil
	}
	segs := d.segmenter.Segment(input)
	seen := map[string]Candidate{}
	for _, seg := range segs {
		d.collectExact(seg.Syllables, seen)
		if len(seg.Syllables) > 0 {
			d.collectPartialWords(seg.Syllables, seen)
			d.collectLattice(seg.Syllables, seen)
		}
		if seg.Remainder != "" {
			d.collectPrefix(seg, prefixLimit, seen)
		}
	}
	return seen
}

func (d *Decoder) DecodeSyllables(syllables []string, remainder string) []Candidate {
	seen := d.collectSyllableCandidates(syllables, remainder, d.limit)
	if len(seen) == 0 {
		return nil
	}
	return d.finish(seen)
}

func (d *Decoder) DecodeSyllablesPage(syllables []string, remainder string, offset, limit int) ([]Candidate, bool) {
	if offset < 0 {
		offset = 0
	}
	if limit <= 0 {
		limit = d.limit
	}
	seen := d.collectSyllableCandidates(syllables, remainder, offset+limit+1)
	return sliceSortedCandidates(seen, offset, limit)
}

func (d *Decoder) collectSyllableCandidates(syllables []string, remainder string, prefixLimit int) map[string]Candidate {
	if d == nil || d.dict == nil {
		return nil
	}
	if len(syllables) == 0 && remainder == "" {
		return nil
	}
	seen := map[string]Candidate{}
	if len(syllables) > 0 {
		d.collectExact(syllables, seen)
		d.collectPartialWords(syllables, seen)
	}
	if remainder != "" {
		d.collectPrefix(Segmentation{Syllables: syllables, Remainder: remainder}, prefixLimit, seen)
	}
	return seen
}

func sliceSortedCandidates(seen map[string]Candidate, offset, limit int) ([]Candidate, bool) {
	if len(seen) == 0 || limit <= 0 {
		return nil, false
	}
	all := make([]Candidate, 0, len(seen))
	for _, cand := range seen {
		if cand.Composed {
			continue
		}
		all = append(all, cand)
	}
	if len(all) == 0 || offset >= len(all) {
		return nil, false
	}
	sort.SliceStable(all, func(i, j int) bool {
		return betterCandidate(all[i], all[j])
	})
	end := offset + limit
	hasMore := end < len(all)
	if end > len(all) {
		end = len(all)
	}
	return all[offset:end], hasMore
}

func (d *Decoder) DecodeSyllablePaths(paths [][]string, remainder string) []Candidate {
	if d == nil || d.dict == nil {
		return nil
	}
	if len(paths) == 0 {
		return d.DecodeSyllables(nil, remainder)
	}
	if len(paths) == 1 {
		return d.DecodeSyllables(paths[0], remainder)
	}
	lists := make([][]Candidate, 0, len(paths))
	for _, path := range paths {
		lists = append(lists, d.DecodeSyllables(path, remainder))
	}
	return interleaveCandidateLists(lists, d.limit)
}

func interleaveCandidateLists(lists [][]Candidate, limit int) []Candidate {
	if limit <= 0 {
		limit = 96
	}
	indexes := make([]int, len(lists))
	seen := map[string]struct{}{}
	out := make([]Candidate, 0, limit)
	for len(out) < limit {
		progressed := false
		for i, list := range lists {
			for indexes[i] < len(list) {
				cand := list[indexes[i]]
				indexes[i]++
				if _, ok := seen[cand.Text]; ok {
					continue
				}
				seen[cand.Text] = struct{}{}
				out = append(out, cand)
				progressed = true
				break
			}
			if len(out) >= limit {
				break
			}
		}
		if !progressed {
			break
		}
	}
	return out
}

func (d *Decoder) finish(seen map[string]Candidate) []Candidate {
	if len(seen) == 0 {
		return nil
	}
	byLen := map[int][]Candidate{}
	maxLen := 0
	for _, cand := range seen {
		n := len(cand.Syllables)
		if n > maxLen {
			maxLen = n
		}
		byLen[n] = append(byLen[n], cand)
	}
	for n, group := range byLen {
		sort.SliceStable(group, func(i, j int) bool {
			return betterCandidate(group[i], group[j])
		})
		byLen[n] = group
	}
	out := make([]Candidate, 0, d.limit)
	used := map[string]struct{}{}
	appendUnique := func(cands []Candidate, max int) {
		added := 0
		for _, cand := range cands {
			if max > 0 && added >= max {
				break
			}
			if _, ok := used[cand.Text]; ok {
				continue
			}
			used[cand.Text] = struct{}{}
			out = append(out, cand)
			added++
		}
	}
	filtered := map[int][]Candidate{}
	incompleteByLen := map[int][]Candidate{}
	hasIncomplete := false
	for n := maxLen; n >= 1; n-- {
		group := byLen[n]
		exact := make([]Candidate, 0, len(group))
		incomplete := make([]Candidate, 0, len(group))
		for _, cand := range group {
			if cand.Incomplete {
				incomplete = append(incomplete, cand)
				hasIncomplete = true
				continue
			}
			if cand.Composed {
				continue
			}
			exact = append(exact, cand)
		}
		filtered[n] = exact
		incompleteByLen[n] = incomplete
	}
	if hasIncomplete {
		for n := 1; n <= maxLen; n++ {
			appendUnique(shortIncomplete(incompleteByLen[n]), shortIncompleteQuota(n))
		}
	}
	for n := maxLen; n >= 1; n-- {
		appendUnique(filtered[n], exactQuota(n, maxLen, d.limit))
	}
	if hasIncomplete {
		for n := 1; n <= maxLen; n++ {
			appendUnique(incompleteByLen[n], shortIncompleteQuota(n))
		}
	}
	if remainder := byLen[0]; len(remainder) > 0 {
		appendUnique(shortIncomplete(remainder), 4)
	}
	if len(out) < d.limit {
		for n := 1; n <= maxLen && len(out) < d.limit; n++ {
			appendUnique(shortIncomplete(incompleteByLen[n]), d.limit-len(out))
		}
		for n := maxLen; n >= 1 && len(out) < d.limit; n-- {
			appendUnique(filtered[n], d.limit-len(out))
		}
		for n := 1; n <= maxLen && len(out) < d.limit; n++ {
			appendUnique(incompleteByLen[n], d.limit-len(out))
		}
		if remainder := byLen[0]; len(remainder) > 0 && len(out) < d.limit {
			appendUnique(remainder, d.limit-len(out))
		}
	}
	if len(out) > d.limit {
		out = out[:d.limit]
	}
	return out
}

func shortIncomplete(cands []Candidate) []Candidate {
	out := make([]Candidate, 0, len(cands))
	for _, cand := range cands {
		if len([]rune(cand.Text)) <= 2 {
			out = append(out, cand)
		}
	}
	return out
}

func shortIncompleteQuota(n int) int {
	if n <= 1 {
		return 8
	}
	if n == 2 {
		return 6
	}
	return 2
}

func exactQuota(n, maxLen, limit int) int {
	if n <= 1 {
		if limit <= 36 {
			return 12
		}
		q := limit / 3
		if q < 12 {
			q = 12
		}
		return q
	}
	if n == maxLen {
		return 1
	}
	if limit <= 36 {
		return 2
	}
	q := limit / 12
	if maxLen > 4 {
		perLevel := limit / (maxLen * 2)
		if perLevel < q {
			q = perLevel
		}
	}
	if q < 2 {
		q = 2
	}
	return q
}

func composedQuota(n, maxLen int) int {
	if n == maxLen {
		return 2
	}
	return 0
}

func betterCandidate(a, b Candidate) bool {
	si := len(a.Syllables)
	sj := len(b.Syllables)
	if a.Incomplete != b.Incomplete {
		if a.Incomplete && si > sj {
			return true
		}
		if b.Incomplete && sj > si {
			return false
		}
		return !a.Incomplete && b.Incomplete
	}
	if a.Incomplete {
		if si != sj {
			return si < sj
		}
		ri := len([]rune(a.Text))
		rj := len([]rune(b.Text))
		if ri != rj {
			return ri < rj
		}
	} else if si != sj {
		return si > sj
	}
	if a.Composed != b.Composed {
		return !a.Composed && b.Composed
	}
	if a.Score != b.Score {
		return a.Score > b.Score
	}
	if !a.Incomplete {
		ri := len([]rune(a.Text))
		rj := len([]rune(b.Text))
		if ri != rj {
			return ri > rj
		}
	}
	return a.Text < b.Text
}

func (d *Decoder) collectExact(syllables []string, seen map[string]Candidate) {
	if len(syllables) == 0 {
		return
	}
	comment := joinComment(syllables)
	for _, entry := range d.lookupExact(syllables) {
		addCandidate(seen, Candidate{
			Text:      entry.Text,
			Comment:   comment,
			Score:     int32(clampScore(entry.Weight)),
			Syllables: append([]string(nil), syllables...),
		})
	}
}

func (d *Decoder) collectPrefix(seg Segmentation, limit int, seen map[string]Candidate) {
	entries := d.lookupPrefix(seg.Syllables, seg.Remainder, limit)
	for i, entry := range entries {
		if limit > 0 && i >= limit {
			break
		}
		addCandidate(seen, Candidate{
			Text:       entry.Text,
			Comment:    joinComment(entry.Syllables),
			Score:      int32(clampScore(entry.Weight / 2)),
			Syllables:  append([]string(nil), entry.Syllables...),
			Incomplete: true,
		})
	}
}

func (d *Decoder) collectPartialWords(syllables []string, seen map[string]Candidate) {
	n := len(syllables)
	if n <= 1 {
		return
	}
	for end := n - 1; end >= 1; end-- {
		piece := syllables[:end]
		comment := joinComment(piece)
		for _, entry := range d.lookupExact(piece) {
			addCandidate(seen, Candidate{
				Text:      entry.Text,
				Comment:   comment,
				Score:     int32(clampScore(entry.Weight)),
				Syllables: append([]string(nil), piece...),
			})
		}
	}
}

func (d *Decoder) collectLattice(syllables []string, seen map[string]Candidate) {
	n := len(syllables)
	if n <= 1 {
		return
	}
	hasExact := len(d.lookupExact(syllables)) > 0
	best := make([][]latticeCell, n+1)
	best[0] = []latticeCell{{"", 0, 0}}
	for start := 0; start < n; start++ {
		if len(best[start]) == 0 {
			continue
		}
		for end := start + 1; end <= n; end++ {
			piece := syllables[start:end]
			entries := d.lookupExact(piece)
			if len(entries) == 0 {
				continue
			}
			limitEntries := entries
			if len(limitEntries) > 4 {
				limitEntries = limitEntries[:4]
			}
			for _, prev := range best[start] {
				for _, entry := range limitEntries {
					nextScore := prev.score + uint64(entry.Weight) + 1
					nextText := prev.text + entry.Text
					best[end] = append(best[end], latticeCell{
						text:     nextText,
						score:    nextScore,
						segments: prev.segments + 1,
					})
				}
			}
			if len(best[end]) > 16 {
				sort.SliceStable(best[end], func(i, j int) bool {
					return best[end][i].score > best[end][j].score
				})
				best[end] = dedupeCells(best[end][:16])
			}
		}
	}
	limitComposed := 4
	if hasExact {
		limitComposed = 2
	}
	cells := best[n]
	sort.SliceStable(cells, func(i, j int) bool {
		return cells[i].score > cells[j].score
	})
	added := 0
	for _, item := range cells {
		if item.text == "" || item.segments <= 1 {
			continue
		}
		if _, exists := seen[item.text]; exists {
			continue
		}
		score := item.score
		if item.segments > 1 {
			score = score / uint64(item.segments*item.segments)
		}
		addCandidate(seen, Candidate{
			Text:      item.text,
			Comment:   joinComment(syllables),
			Score:     int32(clampScore(uint32(min64(score, 1<<31-1)))),
			Syllables: append([]string(nil), syllables...),
			Composed:  true,
		})
		added++
		if added >= limitComposed {
			break
		}
	}
}

func dedupeCells(in []latticeCell) []latticeCell {
	seen := map[string]struct{}{}
	out := in[:0]
	for _, item := range in {
		if _, ok := seen[item.text]; ok {
			continue
		}
		seen[item.text] = struct{}{}
		out = append(out, item)
	}
	return out
}

func addCandidate(seen map[string]Candidate, cand Candidate) {
	prev, ok := seen[cand.Text]
	if !ok {
		seen[cand.Text] = cand
		return
	}
	if betterCandidate(cand, prev) {
		seen[cand.Text] = cand
	}
}

func joinComment(syllables []string) string {
	if len(syllables) == 0 {
		return ""
	}
	out := syllables[0]
	for i := 1; i < len(syllables); i++ {
		out += "'" + syllables[i]
	}
	return out
}

func clampScore(v uint32) uint32 {
	if v > 1<<31-1 {
		return 1<<31 - 1
	}
	return v
}

func min64(a, b uint64) uint64 {
	if a < b {
		return a
	}
	return b
}
