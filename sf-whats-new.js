/* What's new on test: the list testing.html shows (19 Nov 2026; 9 Dec: no monthly release).
   Build chats keep this current: when a floor-lane build is delivered to test, its change moves from "coming" to
   "changes", with what changed and a few things to try that a tester can do by clicking. Office-lane changes go straight
   to live and are not listed here. Rules, so ticks and notes stay attached:
   - a change's key and each try's key never change once delivered (a tick or a note is saved against them);
   - add new tries at the end with new keys; to retire one, set gone: true rather than removing it;
   - a change leaves the list at the first build after it is live (the notes stay in the database).
   Plain old JavaScript; nothing here is secret (the repo is public). */
var SF_WHATS_NEW = {
  release: "On test now; each change goes to the floor the morning after it has been tried here",
  changes: [
    { key: "notes-page", title: "This page: what’s new and notes", when: "On test from 9 Dec",
      what: "Tap the TEST bar on any test page to get here. Tick what you tried and leave a note; everyone testing sees the same notes.",
      tries: [
        { key: "a", text: "Tap the TEST bar on the tablet page or the office: this page opens." },
        { key: "b", text: "Add a note on your phone and see it on the computer." },
        { key: "c", text: "Luke or David: mark a note dealt with, then copy all notes." } ] },
    { key: "safety", title: "Machine logins read only their own files; the app survives a GitHub error", when: "On test from 9 Dec",
      what: "Two safety fixes. Nothing should look different to anyone, so the test is that everything still works.",
      tries: [
        { key: "a", text: "The tablet page opens as before: the job list, a job’s sheets, a work order page." },
        { key: "b", text: "The office opens as before: Jobs, one job, its photos." },
        { key: "c", text: "Open the test app, close it, turn Wi-Fi off and open it again: it still opens. Turn Wi-Fi back on." } ] },
    { key: "split", title: "Live and test told apart", when: "On test since 17 Nov",
      what: "Every page works out from its address whether it is the live app or the test app, and uses only that one’s database.",
      tries: [
        { key: "a", text: "The TEST bar shows on the tablet page, the office, Delivery and the TV page." },
        { key: "b", text: "Signing in shows test’s jobs, not the floor’s." },
        { key: "c", text: "Anything saved from test lands in a folder named Production TEST." } ] },
    { key: "machine-folder", title: "Machine files: the folder box always fills in", when: "On test from 9 Dec",
      what: "On 24 Nov the Homag’s Chrome never said which folder it remembered, so the box stayed empty and Get files stayed grey. Now Chrome gets 6 seconds, then the box offers Choose the folder.",
      tries: [
        { key: "a", text: "On your computer open the test Machine files page (machine.html on the test address): the TEST bar and the Sign in box show." },
        { key: "b", text: "Only with a machine login on test: sign in, and the box at the top fills in within a few seconds." } ] },
    { key: "save-silent", title: "The office’s save and Purchasing when Chrome stops answering", when: "On test from 9 Dec; on the floor’s office since 1 Dec",
      what: "The OneDrive page lists the folders even when Chrome won’t say whether the page may use them, and Save now never sits on Saving… for good. Purchasing loads whatever Chrome does.",
      tries: [
        { key: "a", text: "The office’s ☰ menu shows Version 2026-12-01.2." },
        { key: "b", text: "☰ OneDrive lists your Production TEST folders within a few seconds of opening." },
        { key: "c", text: "Save now either saves or stops within about 20 seconds with a plain message." },
        { key: "d", text: "Purchasing opens on Buy within a few seconds." } ] }
  ],
  coming: [
    { title: "QC checklist floor screen", what: "Assembly / QC checks each piece against the work order page, section by section, and signs." },
    { title: "Jesse’s login for the metal shop", what: "Metal’s work orders to look at, and Metal’s Supplies tab to ask for something to be bought." }
  ]
};
