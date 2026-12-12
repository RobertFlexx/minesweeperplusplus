package service

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"maps"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strconv"
	"strings"
)

const checkpointEvery = 128
const maxPending = 1024
const maxTransaction = 8 << 20

type transaction struct {
	Sequence uint64
	Accounts map[string]Account `json:",omitempty"`
	Scores   []Score            `json:",omitempty"`
	Day      string             `json:",omitempty"`
	Players  map[string]Player  `json:",omitempty"`
	Matches  []Match            `json:",omitempty"`
}

type envelope struct {
	Hash string
	Data json.RawMessage
}

func journalDir(path string) string { return path + ".journal" }
func journalName(n uint64) string   { return fmt.Sprintf("%020d.txn", n) }

func readTransaction(path string) (transaction, error) {
	var tx transaction
	f, err := os.Open(path)
	if err != nil {
		return tx, err
	}
	defer f.Close()
	b, err := io.ReadAll(io.LimitReader(f, maxTransaction+1))
	if err != nil {
		return tx, err
	}
	if len(b) > maxTransaction {
		return tx, errors.New("transaction too large")
	}
	var env envelope
	if err = json.Unmarshal(b, &env); err != nil {
		return tx, err
	}
	hash := sha256.Sum256(env.Data)
	if hex.EncodeToString(hash[:]) != env.Hash {
		return tx, errors.New("transaction checksum mismatch")
	}
	err = json.Unmarshal(env.Data, &tx)
	return tx, err
}

func journalFiles(path string) ([]string, error) {
	entries, err := os.ReadDir(journalDir(path))
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	var files []string
	for _, entry := range entries {
		n := entry.Name()
		if strings.HasPrefix(n, ".ms-") {
			continue
		}
		if entry.Type()&os.ModeType != 0 || len(n) != 24 || !strings.HasSuffix(n, ".txn") {
			return nil, fmt.Errorf("unexpected journal entry %s", n)
		}
		if _, err := strconv.ParseUint(n[:20], 10, 64); err != nil {
			return nil, err
		}
		files = append(files, n)
	}
	sort.Strings(files)
	return files, nil
}

func recoverDatabase(path string) (disk, error) {
	d, err := load(path)
	if err != nil {
		return d, err
	}
	files, err := journalFiles(path)
	if err != nil {
		return d, err
	}
	if len(files) > 0 {
		if _, err := os.Stat(path); err != nil {
			return d, errors.New("checkpoint missing")
		}
	}
	// only entries still to replay count toward the limit
	pending := files[:0]
	for _, name := range files {
		if seq, _ := strconv.ParseUint(name[:20], 10, 64); seq > d.Sequence {
			pending = append(pending, name)
		}
	}
	if len(pending) > 2*maxPending {
		return d, errors.New("journal exceeds recovery limit")
	}
	for _, name := range pending {
		seq, _ := strconv.ParseUint(name[:20], 10, 64)
		if seq != d.Sequence+1 {
			return d, fmt.Errorf("journal gap at %s", name)
		}
		tx, err := readTransaction(filepath.Join(journalDir(path), name))
		if err != nil {
			return d, fmt.Errorf("%s: %w", name, err)
		}
		if tx.Sequence != seq {
			return d, errors.New("transaction sequence mismatch")
		}
		applyTransaction(&d, tx)
	}
	return d, nil
}

func applyTransaction(d *disk, tx transaction) {
	for name, a := range tx.Accounts {
		d.Accounts[name] = a
	}
	if len(tx.Scores) > 0 {
		d.Scores = mergeScores(d.Scores, tx.Scores, tx.Day)
	}
	if len(tx.Players) > 0 && d.Players == nil {
		d.Players = map[string]Player{}
	}
	for name, p := range tx.Players {
		d.Players[name] = p
	}
	if len(tx.Matches) > 0 {
		// keep the newest; reslicing leaves a running checkpoint's view intact
		d.Matches = append(d.Matches, tx.Matches...)
		if over := len(d.Matches) - maxMatches; over > 0 {
			d.Matches = d.Matches[over:]
		}
	}
	d.Sequence = tx.Sequence
}

func mergeScores(existing, incoming []Score, day string) []Score {
	out := append([]Score(nil), existing...)
	for _, v := range incoming {
		found := false
		for i, old := range out {
			if old.Name == v.Name && old.Mode == v.Mode && old.Difficulty == v.Difficulty && old.Day == v.Day && (v.Mode != "daily" || old.Generator == v.Generator) {
				found = true
				if v.MS < old.MS {
					out[i] = v
				}
				break
			}
		}
		if !found {
			out = append(out, v)
		}
	}
	return retainScores(out, day)
}

// commit runs under the service lock.
func (s *Service) commit(tx transaction) error {
	fail := func(err error) error {
		if s.storageErr == nil || s.storageErr.Error() != err.Error() {
			log.Printf("storage: %v", err)
		}
		s.storageErr = err
		return err
	}
	if s.data.Sequence-s.checkpointSeq >= maxPending {
		// never block on a running checkpoint while holding s.mu
		if !s.ckpt.TryLock() {
			return fail(errors.New("journal full while a checkpoint is running"))
		}
		err := s.checkpoint()
		s.ckpt.Unlock()
		if err != nil {
			return fail(err)
		}
	}
	st, err := os.Stat(s.path)
	if err != nil {
		return fail(err)
	}
	if !st.Mode().IsRegular() {
		return fail(errors.New("database is not a regular file"))
	}
	tx.Sequence = s.data.Sequence + 1
	data, err := json.Marshal(tx)
	if err != nil {
		return fail(err)
	}
	hash := sha256.Sum256(data)
	b, err := json.Marshal(envelope{hex.EncodeToString(hash[:]), data})
	if err != nil {
		return fail(err)
	}
	if len(b) > maxTransaction {
		return fail(errors.New("transaction too large"))
	}
	dir := journalDir(s.path)
	if !s.journalReady {
		if err = os.MkdirAll(dir, 0700); err != nil {
			return fail(err)
		}
		if err = syncDir(filepath.Dir(dir)); err != nil {
			return fail(err)
		}
		s.journalReady = true
	}
	dest := filepath.Join(dir, journalName(tx.Sequence))
	if _, err = os.Lstat(dest); err == nil {
		previous, err := os.ReadFile(dest)
		if err != nil || !bytes.Equal(previous, b) {
			return fail(errors.New("unresolved transaction; restart required"))
		}
		if err = syncDir(dir); err != nil {
			return fail(err)
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		return fail(err)
	} else if err = atomicWrite(dest, b); err != nil {
		// the rename may have landed; free the slot for the retry
		_ = os.Remove(dest)
		s.journalReady = false
		return fail(err)
	}
	applyTransaction(&s.data, tx)
	s.storageErr = nil
	return nil
}

func syncDir(path string) error {
	f, err := os.Open(path)
	if err != nil {
		return err
	}
	defer f.Close()
	return f.Sync()
}

// checkpoint runs under s.mu with s.ckpt held (or before the service is shared).
func (s *Service) checkpoint() error {
	if err := writeCheckpoint(s.path, s.data); err != nil {
		return err
	}
	s.checkpointSeq = s.data.Sequence
	return nil
}

// checkpointConcurrently writes a checkpoint without holding s.mu during I/O.
// Records are never edited in place, so shallow copies are safe.
func (s *Service) checkpointConcurrently() error {
	s.ckpt.Lock()
	defer s.ckpt.Unlock()
	s.mu.Lock()
	path := s.path
	snap := disk{Sequence: s.data.Sequence, Secret: s.data.Secret, Accounts: maps.Clone(s.data.Accounts), Scores: slices.Clone(s.data.Scores), Players: maps.Clone(s.data.Players), Matches: slices.Clone(s.data.Matches)}
	s.mu.Unlock()
	if err := writeCheckpoint(path, snap); err != nil {
		return err
	}
	s.mu.Lock()
	s.checkpointSeq = max(s.checkpointSeq, snap.Sequence)
	s.mu.Unlock()
	return nil
}

func writeCheckpoint(path string, d disk) error {
	if err := save(path, d); err != nil {
		return err
	}
	if err := syncDir(filepath.Dir(path)); err != nil {
		return err
	}
	files, err := journalFiles(path)
	if err != nil {
		return err
	}
	removed := false
	for _, name := range files {
		seq, _ := strconv.ParseUint(name[:20], 10, 64)
		if seq <= d.Sequence {
			if err = os.Remove(filepath.Join(journalDir(path), name)); err != nil && !errors.Is(err, os.ErrNotExist) {
				return err
			}
			removed = true
		}
	}
	if removed {
		return syncDir(journalDir(path))
	}
	return nil
}

func (s *Service) Backup(path string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if err != nil {
		return err
	}
	if err = f.Close(); err != nil {
		return err
	}
	if err = save(path, s.data); err != nil {
		_ = os.Remove(path)
		return err
	}
	return nil
}

func (s *Service) Ready() bool { s.mu.Lock(); defer s.mu.Unlock(); return s.storageErr == nil }
