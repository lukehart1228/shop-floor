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
    { key: "waiting-numbers", title: "Orange numbers where something is waiting, and Office on the tablet’s menu", when: "In the 30 Dec zip",
      what: "The Homag’s page and the Dragon’s Files tab now carry the orange number while files wait to be got, and the browser’s tab says it too, even with another window in front. On the tablets, Issues has an orange number when the office has answered and nobody has opened Issues since. A supervisor with more than one department sees an orange number on the tab of a department that isn’t open when something there is due: a routine task, the month-end count or an answer. For managers, Back to the office is a button on the menu down the side, Office, just above Feedback; it’s no longer in the Department menu.",
      tries: [
        { key: "a", text: "On your computer, open the test site’s Machine files page with the test Homag login and leave another window in front of it. Send a program from Machine files on the test site’s Project Handoff. Within a minute or so the browser’s tab says (1) Homag router." },
        { key: "b", text: "Signed in as the test Metal-Cut login, send a Dragon part file the same way: Files gets an orange number without being opened. Get files, and it goes." },
        { key: "c", text: "On the test tablet, signed in as a supervisor, report a problem. Answer it in the test office, then watch the tablet: within a minute Issues has an orange 1. Open Issues and it goes." },
        { key: "d", text: "Signed in as a supervisor with two departments, answer a problem from the one that isn’t open: its tab at the top gets the orange number within five minutes." },
        { key: "e", text: "Signed in as yourself in the tablet app: Office is just above Feedback, and one tap opens the office." } ] },
    { key: "router-folders", title: "The Homag’s programs in job folders, with shorter names", when: "In the 28 Dec zip",
      what: "Get files on the Homag now puts each program in its job’s own folder, PROJ-00440, inside the folder WoodWOP opens programs from. In there it has the name it was sent with, without the job number: 00440-TB01-LEG.mpr is TB01-LEG.mpr. A new revision arrives as TB01-LEG_r2.mpr, and the one it replaces moves into Old revisions inside the job’s folder. Programs already on the Homag stay where they are, and the Bend-Tech’s files are as before.",
      tries: [
        { key: "a", text: "On your computer, open the test site’s Machine files page with the test Homag login and choose a folder named Production TEST. The box says each job’s programs go in their own folder." },
        { key: "b", text: "Drop a job’s zip that has a Router folder on the test site’s Project Handoff, then press Get files. In Production TEST there’s a folder with the job’s PROJ number, and the program in it has the short name." },
        { key: "c", text: "Send the same program again from Machine files on Project Handoff, then Get files: the new one says _r2 and the first is in Old revisions." } ] },
    { key: "viewer-snapping", title: "Measuring in the 3D design: it takes the corner you meant", when: "In the 28 Dec zip",
      what: "A tap near a corner now takes the corner, not the edge beside it. Distance also takes the middle of an edge, the middle of a flat face and the centre of a hole. After each tap a note says what was taken, and Not that one goes to the next nearest. Angle and Holes work as before.",
      tries: [
        { key: "a", text: "On the test tablet, signed in as Full Custom, open a sheet’s 3D design, tap Measure and tap near a few corners without aiming hard. The note says Corner each time." },
        { key: "b", text: "Tap near the middle of a long edge, then in a bolt hole: Middle of an edge, then Centre of a hole or round." },
        { key: "c", text: "Tap where two corners are close together, then tap Not that one: the orange dot moves to the next nearest." } ] },
    { key: "wide-pages", title: "Work orders on 11 × 17 pages", when: "In the 27 Dec zip",
      what: "The Production Processor has a new 11 × 17 work order page, with the table drawn upside down so Assembly sees where the base goes. It stays switched off until this change is on live. Each table’s small picture is cut from its work order page, so the app now finds it on the new page too: in the lists, on the Arrow tab, on a Delivery trip and on the lumber page. Letter pages look as they do today, and a job can have both.",
      tries: [
        { key: "a", text: "On your computer, drop TEST-00468.zip on the test site’s Project Handoff page and tap Send. (It says the job isn’t in the Monday sync yet: right, for a made-up job.) Then, in the test project’s SQL Editor, run update jobs set is_test = true, phase = 'In Production' where project_id = 'TEST-00468' and which_database() = 'test'; so the Test Supervisor login sees it." },
        { key: "b", text: "On the test tablet, signed in as the Test Supervisor, open TEST-00468: every sheet’s picture shows the whole table, centered. Look again on the Arrow tab and on a Delivery trip." },
        { key: "c", text: "Open a sheet. Can everyone read the page from where they stand? Two fingers make it bigger." },
        { key: "d", text: "In Assembly / QC, start a check on sheets 5 and 6: each section zooms to its own box, and the last one is the Assembly box at the bottom right." },
        { key: "e", text: "Open a job with letter pages: its pictures look the same as before." },
        { key: "f", text: "Print one sheet on 11 × 17 paper and one on letter. (A print from the test site has a TEST bar and an empty second page; one from live has neither.)" },
        { key: "g", text: "Drop TEST-00469.zip the same way, with TEST-00469 in the line. It has a credenza, a repair, a table top alone, a base alone, a KI top and a pallet sheet on a letter page. Each picture shows its piece whole; the base alone says no drawing on source page, because its order has none. A size that isn’t on the order is left out, not shown as a dash." } ] },
    { key: "monday-status", title: "Statuses for Monday: approve the floor’s statuses instead of typing them", when: "In the 27 Dec zip",
      what: "The office’s Operations lists every job where Monday’s Wood, Metal, Full Custom or Assembly/QC Status differs from what the tablets’ counts say, with the counts behind it. A manager ticks and approves; on live the approved ones go to Monday within five minutes, after Monday is read once more, and one changed there meanwhile is asked again instead. Steps forward start ticked. A step back, or No Metal, starts unticked under Look at these first. It never sets Assembly/QC Done or Fixing QC Issues, Metal’s Ready for cut, or Phase: those stay with you. On test nothing is ever sent: an approved one moves to a folded list of what it would have sent. Nothing changes on the tablets. Live stays as it is until it is switched on there.",
      tries: [
        { key: "a", text: "In the test office, Operations › Statuses for Monday, under Needs you: compare a few with Monday’s Orders board and the test tablet’s counts. The list fills within five minutes of the paste. Test’s counts aren’t the real floor’s, so expect differences." },
        { key: "b", text: "On the test tablet, count the last piece of a job’s sheets in one department, say Sanding. Within five minutes (then reload the page) its Wood Status asks to go to Finishing." },
        { key: "c", text: "Tap Approve. Five minutes later, at the bottom of Operations, Statuses for Monday, last 30 days says what it would have sent. Check the job in Monday: it hasn’t changed." },
        { key: "d", text: "On one you disagree with, tap Leave Monday as it is. It goes, and isn’t asked again until the floor or Monday changes." },
        { key: "e", text: "Look for a label you wouldn’t have chosen, such as Wood Status on a job with only cabinets, and leave a note here with the PROJ number." } ] },
    { key: "qc-floor", title: "QC at Assembly / QC: each piece checked against its page, section by section, and signed", when: "On test from 14 Dec",
      what: "On test QC is switched on, so Assembly / QC no longer counts by hand. A sheet's page shows its sections outlined; tap one to zoom to it, then It matches or Something's wrong (a photo and a few words). Each piece needs a photo of it finished, and your signature the first time. Pass sets the count, so the sheet turns turquoise when its last piece passes; Send back logs a Failed QC defect and Re-check opens only what was wrong. If the job gets a new work order after a piece was sent back, its re-check covers every section, because the new page can number them another way (27 Dec). A sheet without sections is checked against the whole page. Checks wait on the tablet with no signal. The office's job and item pages, Job status and the floor TV's Coming up show QC 2 of 4; the job page opens the QC record, and the save files it in Job Data once the last piece passes. Live stays as it is until QC is switched on there.",
      tries: [
        { key: "a", text: "On the test tablet, signed in as Assembly / QC, open a job and a sheet: instead of − and +, it says 0 of n passed QC with QC piece 1. Tap it, take the finished photo, sign once, and tap Pass piece 1. The sheet now says QC 1 of n." },
        { key: "b", text: "QC the next piece but tap Something's wrong: take a photo, type what's wrong, Record it, then Send back. The sheet says Sent back: piece 2, and the defect is on the piece for every department. Tap Re-check piece 2: only what was wrong is open." },
        { key: "c", text: "Turn the tablet's Wi-Fi off and pass a piece: the sheet says 1 check waiting to send. Turn it back on: it sends and the count moves." },
        { key: "d", text: "In the test office, open the job: the facts say QC 1 of n, and Status › QC record › Open it downloads the QC record with your line and signature. The TV's Coming up shows QC 1 of n beside the job." },
        { key: "e", text: "Drop a job's zip whose upload file has qc_sections: the plan says QC sections ride along. Its sheets on the tablet show the outlined sections; a sheet without them shows Checked against the whole page." } ] },
    { key: "lumber-page", title: "The lumber page: every table started at the lumber tablet", when: "On test from 13 Dec",
      what: "A page of its own for the lumber tablet (lumber.html). The tables waiting for lumber are listed by Milling’s finish-by date; tap one for its cut list: which bundle and board length, how to cut each board, about how much width, and what happens to the end. It plans against every job waiting and the offcut rack. Type the width pulled and its board feet come off on hand. Also Full Custom’s pulls, the Offcuts rack, On hand with the settings, and Today with Undo and Entered by mistake. Pulls wait on the tablet when there’s no signal. The Lumber login opens it from the tablet app.",
      tries: [
        { key: "a", text: "On the test tablet, sign in with the test Lumber login: the tablet app opens the lumber page. Pick who’s pulling at the top (a manager adds the names on On hand)." },
        { key: "b", text: "Tap the first table, type a width on its first line and tap Pulled: On hand goes down by its board feet. Then tap Undo within 8 seconds: it goes back." },
        { key: "c", text: "On a line, tap Can’t use these, then Bad boards, then Plan again without them: the cut list changes to other boards." },
        { key: "d", text: "Turn the tablet’s Wi-Fi off, pull a line, then turn it back on: the header says 1 waiting to send, then it sends and shows on Today." },
        { key: "e", text: "The Lumber tab (14 Dec): in the test project’s SQL Editor run select set_lumber_tab('…'); with the address of a test supervisor login, then open the tablet app as that login. Lumber is first beside its own department; tap it and the lumber page opens inside the app." },
        { key: "f", text: "On the Lumber tab, open a table’s cut list, tap the login’s own department, then Lumber again: the same table is still in hand. Signed in as a manager, Lumber is first in the Department menu." },
        { key: "g", text: "A quieter cut list (14 Dec): open a table. Its work order page is beside the cut list (tap it for full size). Each line says Use 10′ (the board), draws the board with its pieces, says how much is spare at the end, then Pull n″ of width. Widths include 13% now." },
        { key: "h", text: "On a line that keeps its end, untick Keep the end: the end of the board turns to spare, and the words say how much is spare and whether boards with end splits will do. Tick it again before you pull." } ] },
    { key: "lumber-office", title: "Lumber pulls, the office side: deliveries by bundle, month-end from the pulls, the buying estimate", when: "On test from 13 Dec",
      what: "Inventory takes each lumber slip with its bundle range (11/12′, 9/10′ …), and a slip without one is flagged until it has one. Month-end goes by the lumber page’s pulls for sheets uploaded from now on, so those have no Not pulled tick; Results shows each lumber count’s gap from on hand and exports the pull log for a chat. Project Handoff keeps each top’s sizes when a job’s upload file has them. Purchasing’s Buy has the lumber buying estimate, marked Estimate, and the reorder flag for long stock. In the office, Lumber opens the lumber page, and Operations shows the lumber flags.",
      tries: [
        { key: "a", text: "Office › Inventory › This month › Deliveries in: add a lumber slip. It asks for the bundle range; choose 11/12′. Then on the lumber page’s On hand, that wood’s 11/12′ is up by the slip." },
        { key: "b", text: "Inventory › This month › Roll-over: a sheet uploaded since this went on says Lumber pulled, or No lumber pulled yet, instead of a Not pulled box." },
        { key: "c", text: "Purchasing › Buy › Lumber: what the loads you get are worth: open it, and on Maple 6/4 type a quote for 11/12′. It says likely a win, likely not, or too close to call." },
        { key: "d", text: "Office › Lumber: the lumber page opens inside the office. Operations lists a line the lumber tablet couldn’t use under Lumber." },
        { key: "e", text: "Inventory › Results: Export lumber pulls downloads this month’s pulls, one row per cut-list line." } ] },
    { key: "extra-tops", title: "Extra tops: a failed or spare top gets a number and is used first", when: "On test from 13 Dec",
      what: "Luke and David log a top that failed or was left over on the lumber page’s Extra tops tab (managers only): why, the sheet it came from, wood, usable width and length, and the thickness it will clean up to. It gets the next number (S-001, S-002 …, never reused) and the screen says to write it on the underside and put it on the extra-tops rack. When a table it fits is started, the lumber tablet shows it above the cut list with Use it, Won’t work and Not there. It fits when it’s the same wood, at least as thick, and each way the same size or at least ½″ bigger, so a big top can go into a smaller table or several. The tab keeps the count: reclaimed first, then logged, reused, thrown out or lost, and on the rack. Logging is a record only: remakes are made as before.",
      tries: [
        { key: "a", text: "In the test office, Lumber › Extra tops: log a top from a sheet that’s waiting, a little bigger than one of its tops. It says Write S-001 on the underside." },
        { key: "b", text: "On the test tablet, the list says Extra top may fit beside that sheet. Open it: S-001 is above the cut list. Tap Use it: the cut list now pulls lumber only for the rest. Undo within 8 seconds puts it back." },
        { key: "c", text: "On another table it fits, tap Won’t work: it isn’t offered there again, but still is for other tables. Today lists it with Entered by mistake." },
        { key: "d", text: "Back on Extra tops, the count shows the reclaimed percentage; Thrown out on a top takes it off the rack, and Entered by mistake in the list below puts it back." } ] }
  ],
  coming: [
    { title: "QC: a check entered by mistake, and David’s view", what: "An Entered by mistake button for a QC check, and the office’s view of QC for David, before QC is switched on for the floor." }
  ]
};
