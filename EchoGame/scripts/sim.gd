# Echo brain — GDScript port of EchoBrain/ for the Godot engine layer.
# Faithful to design-doc §3 (villager = History + State + Wiring), §4 (cheap/deep
# brain split), §5 (instability toggle: attention noise, never outcome noise),
# and §9.1 (gossip + per-villager reputation).
#
# This file mirrors EchoBrain/include/echo/{event,memory,villager,brain,simulation}.h.
# When we eventually compile EchoBrain as a GDExtension, this script becomes a
# thin proxy. For now it's the runtime — small enough to keep in one place.
extends Node


# ----- Data classes -----

class Event:
	var kind: String = ""
	var actor: String = ""
	var recipient: String = ""
	var description: String = ""
	var witnesses: Array = []  # Array of names
	var at_ms: int = 0


class MemoryTrace:
	var event: Event
	var weight: float = 0.0
	var encoded_at_ms: int = 0


class MemoryStore:
	var traces: Array = []  # Array[MemoryTrace]

	func encode(e: Event, weight: float) -> void:
		var t := MemoryTrace.new()
		t.event = e
		t.weight = weight
		t.encoded_at_ms = Time.get_ticks_msec()
		traces.append(t)

	func decay(dt_seconds: float) -> void:
		# Exponential decay; high-weight (formative) memories never decay. Per
		# design-doc §3.1: "High-weight memories essentially never fade."
		const HALF_LIFE := 600.0
		const FORMATIVE_FLOOR := 5.0
		var k: float = log(2.0) / HALF_LIFE
		for t in traces:
			if t.weight > FORMATIVE_FLOOR:
				continue
			t.weight *= exp(-k * dt_seconds)

	func recall_about(subject: String) -> Array:
		var out := []
		for t in traces:
			if t.event.actor == subject or t.event.recipient == subject:
				out.append(t)
		return out


class State:
	var mood: float = 0.0          # -1..1 valence
	var arousal: float = 0.5       # 0..1
	var suspicion_of: Dictionary = {}   # name -> 0..1 (negative regard)
	var affection_of: Dictionary = {}   # name -> 0..1 (positive regard, separate axis)
	var needs: Dictionary = {"food": 0.2, "water": 0.2, "sleep": 0.2}
	var current_attention: String = ""


class Wiring:
	# §11 Q4 open-question: representation of wiring. Map of named pathways with
	# activation weights stands in for now and is enough to round-trip the loop.
	var pathways: Dictionary = {}

	func pathway(p_name: String) -> float:
		return pathways.get(p_name, 0.0)

	func reinforce(p_name: String, delta: float) -> void:
		var w: float = pathways.get(p_name, 0.0)
		pathways[p_name] = clamp(w + delta, 0.0, 1.0)


class Villager:
	var villager_name: String = ""
	var history: MemoryStore
	var state: State
	var wiring: Wiring
	var strangeness_count: int = 0

	func _init(n: String) -> void:
		villager_name = n
		history = MemoryStore.new()
		state = State.new()
		wiring = Wiring.new()


# ----- Brain logic -----

const ROUTINE_KINDS := ["greet", "eat", "drink", "sleep", "work", "weather", "smalltalk"]

# Hand-authored concept library for the local deep brain. Extend over time.
const CONCEPTS := {
	"punch":     {"pathway": "threat",    "weight":  8.0, "mood": -0.6, "susp":  0.7},
	"shove":     {"pathway": "threat",    "weight":  5.0, "mood": -0.4, "susp":  0.5},
	"threaten":  {"pathway": "threat",    "weight":  6.0, "mood": -0.5, "susp":  0.7},
	"yell":      {"pathway": "threat",    "weight":  4.5, "mood": -0.3, "susp":  0.4},
	"theft":     {"pathway": "ownership", "weight":  7.0, "mood": -0.5, "susp":  0.8},
	"stare":     {"pathway": "watched",   "weight":  4.0, "mood": -0.2, "susp":  0.4},
	"teabag":    {"pathway": "dignity",   "weight":  9.0, "mood": -0.8, "susp":  0.9},
	"gift":      {"pathway": "kindness",  "weight":  5.0, "mood":  0.5, "susp": -0.2},
	"compliment":{"pathway": "kindness",  "weight":  3.0, "mood":  0.3, "susp": -0.1},
	"betray":    {"pathway": "betrayal",  "weight": 10.0, "mood": -0.9, "susp":  0.9},
	"sneak":     {"pathway": "watched",   "weight":  6.0, "mood": -0.3, "susp":  0.6},
	"vandalize": {"pathway": "ownership", "weight":  6.5, "mood": -0.5, "susp":  0.7},
	"intrude":   {"pathway": "ownership", "weight":  4.5, "mood": -0.3, "susp":  0.5},
}


# ----- Paranoia (§3.3) -----
# Paranoia is a derived feedback variable: high "watched" / "threat" pathways
# plus high suspicion of someone push it up. When paranoid, the brain encodes
# events with higher weight, which produces more memories, which deepens the
# wiring further. The doc names this loop explicitly.
func paranoia_of(v: Villager) -> float:
	var watched: float = v.wiring.pathway("watched")
	var threat:  float = v.wiring.pathway("threat")
	var max_susp: float = 0.0
	for s in v.state.suspicion_of.values():
		if float(s) > max_susp:
			max_susp = float(s)
	return clampf(watched * 0.4 + threat * 0.4 + max_susp * 0.6, 0.0, 1.0)


func _paranoia_weight_mult(v: Villager) -> float:
	return 1.0 + paranoia_of(v) * 0.5


# Grief: sustained low mood + cumulative weight of betrayal/violence memories.
# Different from paranoia in that it doesn't directly affect encoding — it's a
# diagnostic state shown in the inspector and via *grieving* tag.
func grief_of(v: Villager) -> float:
	if v.state.mood >= -0.15:
		return 0.0
	var loss: float = 0.0
	for t in v.history.traces:
		var k: String = String(t.event.kind)
		if (k == "betray" or k == "punch" or k == "teabag") and t.weight > 5.0:
			loss += t.weight * 0.04
	return clampf((-v.state.mood) * 0.6 + loss, 0.0, 1.0)


# Dread: high arousal × threat-pathway. The body knows something is wrong even
# if no specific actor is in mind. Distinct from paranoia (which is fixated).
func dread_of(v: Villager) -> float:
	var threat: float = v.wiring.pathway("threat")
	return clampf(v.state.arousal * 0.55 + threat * 0.65, 0.0, 1.0) if threat > 0.20 else 0.0


func _cheap_interpret(e: Event, v: Villager) -> Dictionary:
	if not (e.kind in ROUTINE_KINDS):
		return {"handled": false, "weight": 0.0, "note": "unrecognized", "via": "cheap"}
	var w: float = 0.5 * _paranoia_weight_mult(v)
	v.history.encode(e, w)
	if e.kind == "eat":
		v.state.needs["food"] = 0.0
	elif e.kind == "drink":
		v.state.needs["water"] = 0.0
	elif e.kind == "sleep":
		v.state.needs["sleep"] = 0.0
	return {"handled": true, "weight": w, "note": "routine", "via": "cheap"}


func _deep_interpret(e: Event, v: Villager) -> Dictionary:
	var paranoia_mult := _paranoia_weight_mult(v)
	if CONCEPTS.has(e.kind):
		var c: Dictionary = CONCEPTS[e.kind]
		var w: float = float(c["weight"]) * paranoia_mult
		v.history.encode(e, w)
		v.wiring.reinforce(String(c["pathway"]), 0.2)
		v.state.mood = clamp(v.state.mood + float(c["mood"]), -1.0, 1.0)
		if e.actor != "" and e.actor != v.villager_name:
			var d: float = float(c["susp"])
			if d >= 0.0:
				var s: float = v.state.suspicion_of.get(e.actor, 0.0)
				v.state.suspicion_of[e.actor] = clamp(s + d, 0.0, 1.0)
			else:
				# Kind concept: forgive (suspicion down) AND build affection.
				var s2: float = v.state.suspicion_of.get(e.actor, 0.0)
				v.state.suspicion_of[e.actor] = clamp(s2 + d, 0.0, 1.0)
				var a: float = v.state.affection_of.get(e.actor, 0.0)
				v.state.affection_of[e.actor] = clamp(a + (-d), 0.0, 1.0)
		v.state.arousal = minf(1.0, v.state.arousal + 0.3)
		v.state.current_attention = String(c["pathway"])
		return {"handled": true, "weight": w,
				"note": "concept:" + String(c["pathway"]), "via": "deep"}
	# SSR-tier fallback per §3.3 (formal SSR system is §10.1, later).
	var ssr_w: float = 6.0 * paranoia_mult
	v.history.encode(e, ssr_w)
	v.wiring.reinforce("strangeness", 0.15)
	v.state.arousal = minf(1.0, v.state.arousal + 0.2)
	if e.actor != "":
		var s: float = v.state.suspicion_of.get(e.actor, 0.0)
		v.state.suspicion_of[e.actor] = clamp(s + 0.3, 0.0, 1.0)
	v.state.current_attention = "strangeness"
	v.strangeness_count += 1
	return {"handled": true, "weight": ssr_w, "note": "SSR-tier", "via": "ssr"}


# ----- Simulation -----

var villagers: Dictionary = {}  # name -> Villager
var instability_on: bool = false
var rng := RandomNumberGenerator.new()
var time_of_day: float = 0.30  # set by main.gd each frame; 0=midnight, 0.5=noon
var time_scale: float = 1.0    # set by main.gd: 1, 2, or 4. Used by villager_body
                               # to scale walking speed so motion keeps up with sim ticks.

signal event_dispatched(villager_name: String, event_kind: String, note: String, via: String)
signal gossip_propagated(teller: String, listener: String, subject: String)


func add_villager(n: String) -> Villager:
	var v := Villager.new(n)
	villagers[n] = v
	return v


func find(n: String) -> Villager:
	return villagers.get(n, null)


func dispatch(e: Event) -> int:
	var count := 0
	var seen := {}
	var to_run := [e.recipient]
	for w in e.witnesses:
		to_run.append(w)
	for nm in to_run:
		if seen.has(nm):
			continue
		seen[nm] = true
		var v: Villager = villagers.get(nm, null)
		if v == null:
			continue
		var first := _cheap_interpret(e, v)
		var result: Dictionary = first
		if not first["handled"]:
			result = _deep_interpret(e, v)
		event_dispatched.emit(nm, e.kind, String(result["note"]), String(result["via"]))
		count += 1
	return count


func gossip(teller_name: String, listener_name: String, subject: String) -> bool:
	var teller: Villager = villagers.get(teller_name, null)
	var listener: Villager = villagers.get(listener_name, null)
	if teller == null or listener == null:
		return false
	var tr: Array = teller.history.recall_about(subject)
	if tr.is_empty():
		return false
	var pick: MemoryTrace = tr[0]
	for t in tr:
		if t.weight > pick.weight:
			pick = t
	# Derived hearsay event at half weight.
	var derived := Event.new()
	derived.kind = "gossip:" + pick.event.kind
	derived.actor = pick.event.actor
	derived.recipient = listener_name
	derived.description = teller_name + " told " + listener_name + ": " + pick.event.description
	derived.at_ms = Time.get_ticks_msec()
	listener.history.encode(derived, pick.weight * 0.5)
	if derived.actor != "" and derived.actor != listener_name:
		var s: float = listener.state.suspicion_of.get(derived.actor, 0.0)
		listener.state.suspicion_of[derived.actor] = clamp(s + 0.15, 0.0, 1.0)
	gossip_propagated.emit(teller_name, listener_name, subject)
	return true


func tick(dt_seconds: float) -> void:
	for v in villagers.values():
		v.history.decay(dt_seconds)
		# Living stats tick (§6.2 says player + villagers under same constraints).
		# Sleeping villagers don't get tireder, and they recover sleep need fast.
		var n: Dictionary = v.state.needs
		n["food"]  = clampf(n.get("food",  0.0) + dt_seconds / 360.0, 0.0, 1.0)
		n["water"] = clampf(n.get("water", 0.0) + dt_seconds / 240.0, 0.0, 1.0)
		# Sleep tick is gated by main.gd via reset_sleep_need() when sleeping


func make_event(kind: String, actor: String, recipient: String, witnesses: Array = []) -> Event:
	var e := Event.new()
	e.kind = kind
	e.actor = actor
	e.recipient = recipient
	e.description = "the " + actor + " " + kind + "s " + recipient
	for w in witnesses:
		e.witnesses.append(w)
	e.at_ms = Time.get_ticks_msec()
	return e


# §5 instability toggle. Outcomes are never randomized — only attention.
func set_instability(on: bool) -> void:
	instability_on = on


func toggle_instability() -> bool:
	instability_on = not instability_on
	return instability_on


func attention_noise() -> float:
	if not instability_on:
		return 0.0
	return rng.randf()


# Used by main.gd to advance/recede sleep need based on whether the villager is
# in their bed. Kept here so all need bookkeeping lives next to the brain.
func nudge_sleep_need(villager_name: String, delta_seconds: float, recovering: bool) -> void:
	var v: Villager = villagers.get(villager_name, null)
	if v == null:
		return
	if recovering:
		v.state.needs["sleep"] = clampf(v.state.needs.get("sleep", 0.0) - delta_seconds / 80.0, 0.0, 1.0)
	else:
		v.state.needs["sleep"] = clampf(v.state.needs.get("sleep", 0.0) + delta_seconds / 600.0, 0.0, 1.0)


func _ready() -> void:
	_setup_villagers()
	_try_load_save()


# Builds (or rebuilds) the canonical 12 villagers with their authored wiring +
# starting memories. Called from _ready and from reset_simulation.
# Modern small-town roster: mix of ages, jobs, and starting wiring.
func _setup_villagers() -> void:
	rng.seed = 0xC0FFEE
	# Original five — kept so save files from earlier alphas still partially load.
	add_villager("Greta").wiring.reinforce("betrayal", 0.4)
	add_villager("Bram").wiring.reinforce("curiosity", 0.6)
	add_villager("Astrid").wiring.reinforce("ownership", 0.5)
	var aldric := add_villager("Aldric")
	aldric.wiring.reinforce("threat", 0.55)
	aldric.wiring.reinforce("watched", 0.35)
	add_villager("Nora").wiring.reinforce("kindness", 0.65)
	# Seven new neighbours.
	add_villager("Mara").wiring.reinforce("curiosity", 0.45)
	add_villager("Theo").wiring.reinforce("kindness", 0.50)
	var jude := add_villager("Jude")
	jude.wiring.reinforce("threat", 0.30)
	jude.wiring.reinforce("dignity", 0.35)
	add_villager("Lila").wiring.reinforce("ownership", 0.40)
	add_villager("Owen").wiring.reinforce("watched", 0.50)
	add_villager("Pia").wiring.reinforce("kindness", 0.40)
	add_villager("Cal").wiring.reinforce("strangeness", 0.30)
	_seed_authored_history()


# Wipe everything and rebuild from authored defaults. Called by main.gd's
# F12 → restart dialog. Caller is expected to follow up with
# get_tree().reload_current_scene() to rebuild bodies/UI.
func reset_simulation() -> void:
	villagers.clear()
	instability_on = false
	time_of_day = 0.30
	var d := DirAccess.open("user://")
	if d != null and d.file_exists("echo_save.json"):
		d.remove("echo_save.json")
	_setup_villagers()


func _seed_authored_history() -> void:
	# Each villager gets a small history: one formative event + a couple smaller
	# moments. Not a full life log (§11 Q1 still open) but enough to make
	# inspections feel like a person, not a slate.
	_authored("Greta",  "betray",     "father",     "her father walked out the night before her wedding",         9.5)
	_authored("Greta",  "stare",      "old neighbour", "an old neighbour watched her crying in the field",       4.0)
	_authored("Greta",  "compliment", "Nora",       "Nora once said her bread was the best in the village",       3.5)

	_authored("Bram",   "wonder",     "kingfisher", "as a child, he watched a kingfisher dive for an hour",       7.0)
	_authored("Bram",   "gift",       "father",     "his father gave him a knife on his eleventh birthday",       6.0)
	_authored("Bram",   "stare",      "stranger",   "a stranger once watched him for a long time at the fair",    4.5)

	_authored("Astrid", "theft",      "thieves",    "thieves cleaned out her parents' house when she was nine",   9.0)
	_authored("Astrid", "intrude",    "stranger",   "a man walked into her house claiming he had the wrong door", 5.5)
	_authored("Astrid", "gift",       "Nora",       "Nora left a basket of mending on her step last spring",      3.5)

	_authored("Aldric", "punch",      "raider",     "in the militia he killed a raider who'd already surrendered",9.5)
	_authored("Aldric", "betray",     "captain",    "his captain promised pay that never came",                   7.0)
	_authored("Aldric", "compliment", "Bram",       "Bram once told him the village sleeps better with him here", 4.0)

	_authored("Nora",   "gift",       "stranger",   "a passing stranger gave her bread the winter her crops failed",8.0)
	_authored("Nora",   "compliment", "Greta",      "Greta said she'd want her at her bedside if it ever came to it",4.5)
	_authored("Nora",   "intrude",    "drunk",      "a drunk wandered into her kitchen one harvest night",        3.5)

	# Mara — barista, restless, fond of regulars.
	_authored("Mara",   "compliment", "Theo",       "Theo told her the café smelled like home on a bad day",      6.5)
	_authored("Mara",   "stare",      "stranger",   "a guy nursed the same coffee for hours watching her work",   5.0)
	_authored("Mara",   "gift",       "Pia",        "Pia brought her a plant when the café opened",               4.0)

	# Theo — works the office. Quietly reliable, hates conflict.
	_authored("Theo",   "yell",       "boss",       "his old boss tore into him at a meeting in front of everyone",7.5)
	_authored("Theo",   "compliment", "Mara",       "Mara remembered his order on day one and every day after",   4.5)
	_authored("Theo",   "betray",     "friend",     "a roommate cleaned out the joint account when he moved out", 8.0)

	# Jude — security, ex-military edge, loyalty to whoever's been straight with him.
	_authored("Jude",   "punch",      "intruder",   "he laid out a man who'd broken into his sister's place at 3am",9.0)
	_authored("Jude",   "betray",     "partner",    "a partner sold him out on a job and walked free",            7.0)
	_authored("Jude",   "compliment", "Pia",        "Pia thanked him for walking her home — meant more than she knew",4.5)

	# Lila — cashier at the corner shop, sharp eye for shoplifters.
	_authored("Lila",   "theft",      "regular",    "a regular she trusted slipped a wallet off the counter",     8.5)
	_authored("Lila",   "stare",      "manager",    "her manager would just stand and watch her shifts, saying nothing",4.5)
	_authored("Lila",   "gift",       "Cal",        "Cal once brought her flowers from his shop after a hard day",4.0)

	# Owen — homemaker, retired teacher, watchful of the neighbourhood.
	_authored("Owen",   "intrude",    "stranger",   "a man tried his back door at midnight years ago",            6.5)
	_authored("Owen",   "stare",      "kid",        "a kid spent a whole afternoon watching his garden through the fence",4.0)
	_authored("Owen",   "compliment", "Nora",       "Nora said his garden was the prettiest on the block",        4.0)

	# Pia — nurse, gentle but seen too much, builds affection easily.
	_authored("Pia",    "gift",       "patient",    "a dying patient pressed a folded note into her hand",        9.0)
	_authored("Pia",    "compliment", "Jude",       "Jude told her she made the worst night of his life bearable",5.0)
	_authored("Pia",    "yell",       "stranger",   "someone at the ER screamed into her face about a wait time", 4.5)

	# Cal — runs the shop next to Lila's; eccentric, easily spooked.
	_authored("Cal",    "stare",      "neighbour",  "a neighbour stood across the street watching his window for hours",6.0)
	_authored("Cal",    "gift",       "Lila",       "Lila brought him soup the week he was sick",                 4.5)
	_authored("Cal",    "vandalize",  "kids",       "kids tagged the front of his shop and he watched on the camera",5.0)


func _authored(villager_name: String, kind: String, actor: String, description: String, weight: float) -> void:
	var v: Villager = villagers.get(villager_name, null)
	if v == null:
		return
	var ev := Event.new()
	ev.kind = kind
	ev.actor = actor
	ev.recipient = villager_name
	ev.description = description
	ev.at_ms = 0
	var t := MemoryTrace.new()
	t.event = ev
	t.weight = weight
	t.encoded_at_ms = 0
	v.history.traces.append(t)


# ----- Save / Load -----

const SAVE_PATH := "user://echo_save.json"

func save_to_disk() -> bool:
	var out := {}
	for n in villagers.keys():
		var v: Villager = villagers[n]
		var traces: Array = []
		for t in v.history.traces:
			traces.append({
				"kind": t.event.kind,
				"actor": t.event.actor,
				"recipient": t.event.recipient,
				"description": t.event.description,
				"weight": t.weight,
				"encoded_at_ms": t.encoded_at_ms,
			})
		out[n] = {
			"mood": v.state.mood,
			"arousal": v.state.arousal,
			"suspicion_of": v.state.suspicion_of.duplicate(),
			"affection_of": v.state.affection_of.duplicate(),
			"needs": v.state.needs.duplicate(),
			"current_attention": v.state.current_attention,
			"pathways": v.wiring.pathways.duplicate(),
			"strangeness_count": v.strangeness_count,
			"traces": traces,
		}
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(out, "\t"))
	f.close()
	return true


func _try_load_save() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if f == null:
		return
	var raw := f.get_as_text()
	f.close()
	var parsed = JSON.parse_string(raw)
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	for n in parsed.keys():
		var v: Villager = villagers.get(n, null)
		if v == null:
			continue
		var rec: Dictionary = parsed[n]
		v.state.mood = float(rec.get("mood", 0.0))
		v.state.arousal = float(rec.get("arousal", 0.5))
		v.state.suspicion_of = (rec.get("suspicion_of", {}) as Dictionary).duplicate()
		v.state.affection_of = (rec.get("affection_of", {}) as Dictionary).duplicate()
		v.state.needs = (rec.get("needs", v.state.needs) as Dictionary).duplicate()
		v.state.current_attention = String(rec.get("current_attention", ""))
		v.wiring.pathways = (rec.get("pathways", {}) as Dictionary).duplicate()
		v.strangeness_count = int(rec.get("strangeness_count", 0))
		var traces: Array = rec.get("traces", [])
		v.history.traces.clear()
		for tr in traces:
			var ev := Event.new()
			ev.kind = String(tr.get("kind", ""))
			ev.actor = String(tr.get("actor", ""))
			ev.recipient = String(tr.get("recipient", ""))
			ev.description = String(tr.get("description", ""))
			var mt := MemoryTrace.new()
			mt.event = ev
			mt.weight = float(tr.get("weight", 0.0))
			mt.encoded_at_ms = int(tr.get("encoded_at_ms", 0))
			v.history.traces.append(mt)
