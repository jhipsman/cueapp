-- marked: the viewer marked this intro or credits on purpose (OK at the
-- start and the end), rather than Cue learning it from a jump or a Next
-- press. A marked one is used exactly as marked, and a learned one never
-- replaces it.
ALTER TABLE skip_marks ADD COLUMN marked INTEGER NOT NULL DEFAULT 0;
