package api

import (
	"log/slog"
	"net/http"
	"time"

	"github.com/jhipsman/cueapp/internal/smoothness"
)

// smoothnessDays is how far back Settings > System > Problems looks.
const smoothnessDays = 7

// POST /api/play/frames {app, version, device, screens: [{screen, frames,
// janky, p50ms, p90ms, p99ms}]}: how smoothly the TV app drew each screen
// since its last report, measured on the TV itself (smoothness package).
func (s *Server) handleTVFrames(w http.ResponseWriter, r *http.Request) {
	var req smoothness.Report
	if err := decodeJSON(r, &req); err != nil || len(req.Screens) == 0 {
		writeError(w, http.StatusBadRequest, "That isn't a frames report.")
		return
	}
	if s.Smoothness != nil {
		if err := s.Smoothness.Record(req); err != nil {
			slog.Warn("frames report not kept", "err", err)
		}
	}
	w.WriteHeader(http.StatusNoContent)
}

// GET /api/system/smoothness: the last week's reports per TV and screen,
// roughest first, and the same as text to paste when asking for help.
func (s *Server) handleSmoothness(w http.ResponseWriter, r *http.Request) {
	devs := []smoothness.Device{}
	if s.Smoothness != nil {
		d, err := s.Smoothness.Since(time.Now().Add(-smoothnessDays * 24 * time.Hour))
		if err != nil {
			writeError(w, http.StatusInternalServerError, "Couldn't read the smoothness reports.")
			return
		}
		devs = d
	}
	clips := recentClipTimes()
	writeJSON(w, http.StatusOK, map[string]any{
		"days":    smoothnessDays,
		"devices": devs,
		"text":    smoothness.Text(devs, smoothnessDays, s.version) + "\n" + clipTimesText(clips),
		"clips":   clips,
	})
}
