extends Node3D
## Pedestrians: gente com vida propria nas calcadas e na praia (B-53).
##
## Cada pedestre tem DESTINO, PRESSA e ROTINA — nao e enfeite que desliza:
##   - anda pela calcada em volta das quadras, canto a canto, no sentido que
##     sorteou (horario ou anti-horario);
##   - ao chegar num canto decide: segue a volta (65%), atravessa a rua (35%) ou
##     PARA (12%) para olhar o celular / esperar alguem;
##   - para atravessar ele ESPERA o sinal: so entra na via quando a rua que ele
##     vai cruzar esta no vermelho para os carros (a mesma fase dos semaforos do
##     transito). Se demorar demais, desiste e segue pela calcada;
##   - na praia caminha pela areia e pelo calcadao, indo e voltando, as vezes
##     parado olhando o mar;
##   - sai da frente do jogador quando ele chega perto e CORRE se um carro
##     aparece em cima dele no meio da travessia;
##   - muda de altura, tom de pele e roupa (semente propria por pessoa: mesma
##     pessoa, mesma roupa, sempre);
##   - de madrugada sobram poucas pessoas na rua; de dia a calcada enche.
##
## Custo com o modelo (B-58): um modelo animado por pessoa, com corte de
## visibilidade curto. O corpo que passa nas provas tem 1 superficie, entao cada
## pessoa custa 1 desenho e a turma pode ser maior; corpo modular (10+) encolhe a
## turma e o alcance. Sem modelo, cai para 3 MultiMesh (caixas) com as pernas
## girando no quadril — nenhum esqueleto, nenhuma animacao.
## A logica e PURA (funcoes estaticas) e testada no CI sem cena.

const Cfg = preload("res://scripts/core/cfg.gd")
const CityGen = preload("res://scripts/world/city_gen.gd")
const ModelProp = preload("res://scripts/world/model_prop.gd")
const Traffic = preload("res://scripts/world/traffic.gd")
const BoneAnim = preload("res://scripts/world/bone_anim.gd")

const BLOCK := Cfg.BLOCK_SIZE
## Meio da calcada: 5 m de meia-rua + 1,5 m dentro da calcada de 3 m.
const RING := 6.5
## No do transito na esquina sudoeste da quadra (0, 0): 1280 / 64.
const NODE_ORIGIN_X := 20

# Estado do pedestre.
const KIND_WALK := 0     # indo para o proximo canto (ou ponto da praia)
const KIND_WAIT := 1     # parado no canto esperando o sinal abrir
const KIND_CROSS := 2    # atravessando a rua
const KIND_IDLE := 3     # parado (celular, conversa, olhando o mar)
const KIND_SHOP := 4     # balconista dentro de uma loja (B-66)
const KIND_FLEE := 5     # correndo de um susto: tiro ou soco (B-83)

const MODE_BLOCK := 0    # calcada em volta da quadra
const MODE_BEACH := 1    # areia e calcadao

# Limites de quadra da cidade desenhada (city_gen): x 0..6144, z 128..2304.
const BMIM := Vector2i(0, 0)
const BMAX := Vector2i(95, 34)

const WALK_MIN := 1.05          # m/s (passo de calcada)
const WALK_MAX := 1.55
const JOG_SPEED := 2.70         # quem esta correndo na orla
const JOG_CHANCE := 0.12
const RUN_PANIC := 2.30         # multiplicador ao ver carro em cima
## Fuga (B-83): com que velocidade a pessoa corre de um tiro e por quanto tempo
## (depois disso ela volta a rotina — a cidade nao fica em panico para sempre).
const FLEE_SPEED := 4.90
const FLEE_TIME := 4.0
const RESPAWN_NEAR := 12.0      # ao voltar para perto do jogador: de 12 a...
const RESPAWN_FAR := 110.0      # ...110 m (fora do susto, dentro do mundo)
const CROSS_CHANCE := 0.35
const IDLE_CHANCE := 0.12
const GIVE_UP := 18.0           # s esperando o sinal antes de desistir
const DODGE_RADIUS := 1.5       # m do jogador: sai da frente
const CAR_PANIC := 9.0          # carro a menos disso durante a travessia: corre

# --- Vida e animacao (B-64) --------------------------------------------------
## Correr de verdade a partir desta velocidade (o clipe de corrida entra no lugar
## do passo).
const RUN_FROM := 2.2
const BLEND_WALK := 0.28        # s de transicao entre parado/andar/correr
const BLEND_ONCE := 0.12        # s de transicao para gesto/queda
## Carro do jogador: acima desta velocidade e a esta distancia, o pedestre cai.
const HIT_SPEED := 3.0
const HIT_RADIUS := 1.7
const DOWN_TIME := 4.5          # s no chao antes de levantar
const GESTURE_TIME := 1.6       # s de gesto de quem esta parado
## Quanto o corpo DESCE ao sentar (B-82): com as pernas dobradas do clipe, quem
## senta na areia nao alcanca o chao a partir da altura de quem esta em pe.
const SIT_DROP := 0.50
## Quantos pedestres viram BALCONISTAS (ficam atras do balcao, dentro da loja).
const SHOPKEEPERS := 3

# --- Modelos externos (B-57) -------------------------------------------------
## Corpos: adultos VESTIDOS da Quaternius ("Ultimate Modular Characters", CC0).
## Tem esqueleto e roupa de gente normal, mas nenhuma animacao propria.
const BODY_PATHS := [
	"res://assets/models/ped-casual.glb",
	"res://assets/models/ped-f-casual.glb",
	"res://assets/models/ped-worker.glb",
	"res://assets/models/ped-f-formal.glb",
	"res://assets/models/ped-beach.glb",
	"res://assets/models/ped-suit.glb",
	"res://assets/models/ped-casual2.glb",
]
## Fonte das animacoes: Quaternius "Animated Human" (CC0, OpenGameArt). So os
## clipes sao usados; eles sao RETARGETADOS para o esqueleto dos corpos acima.
const ANIM_PATH := "res://assets/models/ped-walk.glb"
## Altura final de cada pessoa, em metros (medida na pose, nao no bind pose).
const MODEL_HEIGHT := 1.78
## Os ossos vao do pe ate a cabeca (nao ate o topo do cranio): ~88% da altura.
const BONE_EXTENT := 0.88
const MODEL_PEDS := 12          # teto de pessoas com corpo leve (1-2 superficies)
const MODEL_PEDS_HEAVY := 8     # teto com corpo modular (10+ superficies)
## Os corpos modulares sao feitos de varias pecas (uma por superficie), e cada
## peca e um desenho: o corpo leve aguenta mais gente na rua e enxerga mais longe.
const VIS_RANGE_LIGHT := 100.0  # m
const VIS_RANGE_HEAVY := 80.0   # m: alem disso o pedestre nem e desenhado
## Uma animacao so serve se a MAIORIA das trilhas de osso achar um osso no
## esqueleto do corpo. Com uma trilha so (o "Root") o clipe TOCA e nao mexe
## nada, e o pedestre fica em T-pose deslizando pela rua (B-58).
const MATCH_MIN := 0.60
## Abaixo disso (radianos) a animacao nao dirige o esqueleto de verdade.
const MOTION_MIN := 0.05
## Correcao da frente declarada pelo modelo. O walker da Quaternius olha para o
## -Z do no (a frente do Godot): com +PI ele andava DE COSTAS, o "moonwalk" que o
## autor viu na tela (B-62). Toda a conta de giro fica em `facing_yaw()`.
const MODEL_YAW := 0.0

# Paleta das pessoas. Pele e roupa variam, como na rua de verdade.
const SKINS := [
	Color(0.94, 0.79, 0.67), Color(0.86, 0.69, 0.54), Color(0.74, 0.56, 0.41),
	Color(0.58, 0.41, 0.29), Color(0.44, 0.31, 0.22), Color(0.32, 0.22, 0.17),
]
const SHIRTS := [
	Color(0.90, 0.20, 0.18), Color(0.16, 0.42, 0.72), Color(0.95, 0.93, 0.88),
	Color(0.95, 0.78, 0.18), Color(0.20, 0.55, 0.32), Color(0.72, 0.24, 0.60),
	Color(0.35, 0.36, 0.40), Color(0.98, 0.55, 0.20),
]
const PANTS := [
	Color(0.18, 0.22, 0.34), Color(0.12, 0.12, 0.13), Color(0.55, 0.52, 0.44),
	Color(0.30, 0.36, 0.44), Color(0.42, 0.42, 0.45),
]

## Altura do quadril (onde a perna gira) e da cabeca, em metros.
const HIP_Y := 0.84
const HEAD_Y := 1.62

var peds_total := 28
var peds: Array = []
## Streamer, para achar as lojas perto do jogador (balconista). Pode ser null nos
## testes: sem ele, todos viram pedestre comum.
var streamer = null
var _clock := 0.0
var _follow_t := 0.0
var _visible := 0
var _use_model := false
var _body_kinds: Array = []     # corpos aprovados em choose_bodies()
var _vis_range := VIS_RANGE_HEAVY
var _clips: Dictionary = {}     # nome do clipe -> Animation (de ped-walk.glb)
var _walk_anim := ""
var _idle_anim := ""
var _clip_run := ""
var _clip_jump := ""
var _clip_gesture := ""
var _clip_down := ""
var _holders: Array = []        # Node3D de cada pedestre (modelo animado)
var _anims: Array = []          # AnimationPlayer de cada pedestre
## B-82: atividade de cada pessoa, como {papel: nome do clipe} — so as que o
## esqueleto daquele corpo aceitou (corpo sem osso reconhecido fica sem nenhuma).
var _acts: Array = []
## Por que as atividades entraram (ou nao) no corpo — vai para a telemetria e
## para o log do CI. Sem isso, "ninguem faz nada" e um misterio no Safari.
var act_note := "atividades: nao montadas"
## Cache por corpo dos clipes construidos: Animation e recurso, e o mesmo clipe
## serve para todas as pessoas que usam aquele corpo.
var _act_cache: Dictionary = {}
var _mat: StandardMaterial3D
var _mm_shadow: MultiMeshInstance3D
var _mm_body: MultiMeshInstance3D
var _mm_skin: MultiMeshInstance3D
var _mm_legs: MultiMeshInstance3D


# --- Nucleo puro (sem cena; testado em tests/runner.gd) ----------------------

## Canto sudoeste da quadra `b` no plano XZ (metros).
static func block_origin(b: Vector2i) -> Vector2:
	return Vector2(float(b.x) * BLOCK, Cfg.CITY_MIN_Z + float(b.y) * BLOCK)


static func valid_block(b: Vector2i) -> bool:
	return b.x >= BMIM.x and b.x <= BMAX.x and b.y >= BMIM.y and b.y <= BMAX.y


## Os quatro cantos da calcada da quadra, em ordem de caminhada:
## 0 = sudoeste, 1 = sudeste, 2 = nordeste, 3 = noroeste.
static func corner(b: Vector2i, k: int) -> Vector2:
	var o := block_origin(b)
	var lo := RING
	var hi := BLOCK - RING
	match k:
		0:
			return o + Vector2(lo, lo)
		1:
			return o + Vector2(hi, lo)
		2:
			return o + Vector2(hi, hi)
		_:
			return o + Vector2(lo, hi)


static func next_corner(k: int, clockwise: bool) -> int:
	return (k + 1) % 4 if clockwise else (k + 3) % 4


## Giro em Y para o modelo OLHAR na direcao do passo `dir` (plano XZ: x -> x,
## y -> z). Um no girado em Y leva o -Z local (a frente do Godot, que e a frente
## do walker) para (-sin y, -cos y), entao y = atan2(-dir.x, -dir.y).
## Esta e a unica conta de giro do pedestre: o valor guardado em `yaw` ja sai
## pronto para virar `rotation.y`, sem soma extra na hora de desenhar (era o que
## deixava o pedestre de costas, B-62).
static func facing_yaw(dir: Vector2) -> float:
	if dir.length_squared() < 0.000001:
		return 0.0
	return atan2(-dir.x, -dir.y) + MODEL_YAW


## Qual ATIVIDADE a pessoa faz quando para (B-82). Puro e deterministico: `r` e
## um numero sorteado em [0,1). "" = so fica parado, olhando a rua.
## Na areia as pessoas SENTAM e OLHAM O MAR; na calcada falam no celular,
## conversam e esperam alguem.
static func activity_for(mode: int, r: float) -> String:
	if mode == MODE_BEACH:
		if r < 0.34:
			return "sit"
		if r < 0.62:
			return "sea"
		if r < 0.82:
			return "talk"
		return "phone"
	if r < 0.30:
		return "phone"
	if r < 0.54:
		return "talk"
	if r < 0.70:
		return "wait"
	if r < 0.80:
		return "wave"
	return ""


## Cruzamento que governa a travessia feita do canto `k`: e o semaforo da
## esquina daquele canto (a mesma grade do transito).
static func corner_node(b: Vector2i, k: int) -> Vector2i:
	var dx := 1 if (k == 1 or k == 2) else 0
	var dz := 1 if k >= 2 else 0
	return Vector2i(b.x - NODE_ORIGIN_X + dx, b.y + dz)


## Pode atravessar? `along_x` = atravessar a rua que corre em Z (norte-sul), que
## e a que tem os carros quando a fase `.x` esta verde. Pedestre so entra quando
## os carros daquela via estao parados.
static func can_cross(b: Vector2i, k: int, along_x: bool, t: float) -> bool:
	var st := Traffic.light_states(corner_node(b, k), t)
	return st.x != 2 if along_x else st.y != 2


## Travessia a partir do canto `k` da quadra `b`. Devolve
## [quadra nova, canto novo, destino no plano]. O destino fica sempre a 13 m
## (10 de rua + 1,5 de cada calcada), atravessando a via pela menor distancia.
static func cross_target(b: Vector2i, k: int, along_x: bool) -> Array:
	var nb: Vector2i
	var nc: int
	match k:
		0:
			nb = Vector2i(b.x - 1, b.y) if along_x else Vector2i(b.x, b.y - 1)
			nc = 1 if along_x else 3
		1:
			nb = Vector2i(b.x + 1, b.y) if along_x else Vector2i(b.x, b.y - 1)
			nc = 0 if along_x else 2
		2:
			nb = Vector2i(b.x + 1, b.y) if along_x else Vector2i(b.x, b.y + 1)
			nc = 3 if along_x else 1
		_:
			nb = Vector2i(b.x - 1, b.y) if along_x else Vector2i(b.x, b.y + 1)
			nc = 2 if along_x else 0
	return [nb, nc, corner(nb, nc)]


## Quanta gente ha na rua a essa hora (1.0 = calcada cheia).
static func life_fraction(hour: float) -> float:
	var h := fposmod(hour, 24.0)
	if h < 5.5 or h >= 23.0:
		return 0.35
	if h < 7.0:
		return 0.70
	if h < 21.0:
		return 1.0
	return 0.60


## Pedestre novo, deterministico a partir da semente (mesma pessoa, mesma roupa).
static func spawn_ped(seed_value: int, index: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var jogging := rng.randf() < JOG_CHANCE
	return {
		"rng": rng,
		"index": index,
		"pos": Vector2.ZERO,
		"target": Vector2.ZERO,
		"block": Vector2i.ZERO,
		"corner": 0,
		"pending_block": Vector2i.ZERO,
		"pending_corner": 0,
		"cross_to": Vector2.ZERO,
		"cross_x": true,
		"mode": MODE_BLOCK,
		"kind": KIND_WALK,
		"clockwise": rng.randf() < 0.5,
		"speed": JOG_SPEED if jogging else rng.randf_range(WALK_MIN, WALK_MAX),
		"phase": rng.randf() * TAU,
		"yaw": 0.0,
		"wait": 0.0,
		"waited": 0.0,
		# B-64: vida extra — queda por atropelamento e gesto de quem espera.
		"down_until": -1.0,
		"gesture_until": -1.0,
		"gesture_next": rng.randf_range(4.0, 12.0),
		# B-83: panico — corre para longe do ponto onde houve tiro/soco ate
		# `flee_until`. Quem nao foi apavorado tem -1 (nunca).
		"flee_until": -1.0,
		"flee_from": Vector2.ZERO,
		# B-82: atividade que ele faz quando PARA ("" = so fica parado).
		"activity": "",
		# Os primeiros SHOPKEEPERS viram balconistas quando ha loja perto.
		"shop": index < SHOPKEEPERS,
		"scale": rng.randf_range(0.93, 1.07),
		"skin": SKINS[rng.randi_range(0, SKINS.size() - 1)],
		"shirt": SHIRTS[rng.randi_range(0, SHIRTS.size() - 1)],
		"pants": PANTS[rng.randi_range(0, PANTS.size() - 1)],
	}


## Proximo ponto da caminhada na praia: vai e volta pela areia e pelo calcadao.
static func beach_goal(p: Dictionary) -> Vector2:
	var rng: RandomNumberGenerator = p["rng"]
	var pos: Vector2 = p["pos"]
	var dx := rng.randf_range(18.0, 60.0)
	if rng.randf() < 0.5:
		dx = -dx
	var z := pos.y + rng.randf_range(-14.0, 14.0)
	return Vector2(clampf(pos.x + dx, 12.0, Cfg.WORLD_MAX.x - 12.0),
			clampf(z, 46.0, 124.0))


## Poe o pedestre perto de `focus`: na calcada de uma quadra (modo normal) ou na
## areia/calcadao quando o ponto sorteado cai na praia.
static func place_ped(p: Dictionary, focus: Vector3, near_m: float, far_m: float) -> bool:
	var rng: RandomNumberGenerator = p["rng"]
	var f := Vector2(focus.x, focus.z)
	for attempt in 16:
		var ang := rng.randf() * TAU
		var d := rng.randf_range(near_m, far_m)
		var q := f + Vector2(cos(ang), sin(ang)) * d
		if q.y < Cfg.BEACH_EDGE_Z:
			p["mode"] = MODE_BEACH
			p["pos"] = Vector2(clampf(q.x, 12.0, Cfg.WORLD_MAX.x - 12.0),
					clampf(q.y, 46.0, 124.0))
			p["kind"] = KIND_WALK
			p["wait"] = 0.0
			p["target"] = beach_goal(p)
			return true
		var b := Vector2i(int(floor(q.x / BLOCK)),
				int(floor((q.y - Cfg.CITY_MIN_Z) / BLOCK)))
		if not valid_block(b):
			continue
		p["mode"] = MODE_BLOCK
		p["block"] = b
		p["corner"] = rng.randi_range(0, 3)
		p["pos"] = corner(b, int(p["corner"]))
		p["kind"] = KIND_WALK
		p["wait"] = 0.0
		p["target"] = corner(b, next_corner(int(p["corner"]), bool(p["clockwise"])))
		return true
	return false


# --- Malhas ------------------------------------------------------------------

## Corpo (pe no y = 0): torax e quadril. Cor de vertice neutra — quem da a cor
## final e a cor de instancia (a roupa da pessoa).
static func body_mesh() -> ArrayMesh:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var c := PackedColorArray()
	_append_box(v, n, c, Vector3(0.0, 1.15, 0.0), Vector3(0.38, 0.62, 0.24), Color.WHITE)
	_append_box(v, n, c, Vector3(0.0, 0.92, 0.0), Vector3(0.34, 0.18, 0.22), Color(0.55, 0.55, 0.60))
	return _mesh_from(v, n, c)


## Cabeca, cabelo e bracos (a pele, que a cor de instancia define). Mesma origem
## do corpo, entao usa exatamente a mesma transformacao.
static func skin_mesh() -> ArrayMesh:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var c := PackedColorArray()
	_append_box(v, n, c, Vector3(0.0, HEAD_Y, 0.0), Vector3(0.21, 0.24, 0.21), Color.WHITE)
	# Cabelo: metade do tom da pele, entao escurece junto (sem textura).
	_append_box(v, n, c, Vector3(0.0, HEAD_Y + 0.09, 0.0), Vector3(0.23, 0.10, 0.23),
			Color(0.55, 0.52, 0.50))
	_append_box(v, n, c, Vector3(-0.245, 1.12, 0.0), Vector3(0.10, 0.46, 0.12), Color.WHITE)
	_append_box(v, n, c, Vector3(0.245, 1.12, 0.0), Vector3(0.10, 0.46, 0.12), Color.WHITE)
	return _mesh_from(v, n, c)


## Perna: do quadril (y = 0) para baixo. O giro no quadril vem da instancia.
static func leg_mesh() -> ArrayMesh:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var c := PackedColorArray()
	_append_box(v, n, c, Vector3(0.0, -HIP_Y * 0.5, 0.0), Vector3(0.15, HIP_Y, 0.16), Color.WHITE)
	_append_box(v, n, c, Vector3(0.0, -HIP_Y + 0.03, 0.02), Vector3(0.16, 0.07, 0.24),
			Color(0.25, 0.25, 0.27))
	return _mesh_from(v, n, c)


static func _append_box(v: PackedVector3Array, n: PackedVector3Array, c: PackedColorArray,
		center: Vector3, size: Vector3, col: Color) -> void:
	var h := size * 0.5
	for f in CityGen.CUBE_FACES:
		var fc: Vector3 = f[0]
		var ya: Vector3 = f[1]
		var za: Vector3 = f[2]
		var cc := center + Vector3(fc.x * h.x, fc.y * h.y, fc.z * h.z)
		var yv := Vector3(ya.x * h.x, ya.y * h.y, ya.z * h.z)
		var zv := Vector3(za.x * h.x, za.y * h.y, za.z * h.z)
		var a: Vector3 = cc - yv - zv
		var b: Vector3 = cc + yv - zv
		var d: Vector3 = cc + yv + zv
		var e: Vector3 = cc - yv + zv
		for p in [a, b, d, a, d, e]:
			v.append(p)
			n.append(fc)
			c.append(col)


static func _mesh_from(v: PackedVector3Array, n: PackedVector3Array,
		c: PackedColorArray) -> ArrayMesh:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = n
	arr[Mesh.ARRAY_COLOR] = c
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


# --- Cena --------------------------------------------------------------------

func setup(base_seed: int, focus: Vector3 = Vector3.ZERO) -> void:
	_mat = StandardMaterial3D.new()
	_mat.vertex_color_use_as_albedo = true
	_mat.vertex_color_is_srgb = false
	_mat.roughness = 0.92
	_mat.metallic_specular = 0.1

	# Corpos + animacoes (B-57). Sem os arquivos (ou se o import quebrar) o
	# sistema continua com as caixas coloridas: o jogo nunca fica sem gente.
	_clips = load_clips(ANIM_PATH)
	_walk_anim = pick_clip(_clips, "walk")
	_idle_anim = pick_clip(_clips, "idle")
	# Clipes extras do pack da Quaternius ("Idle, jump, punch, run, walk, work and
	# death"): cada um so e usado se existir no arquivo, entao o jogo nunca
	# depende de um clipe que nao veio (B-64).
	_clip_run = pick_clip(_clips, "run")
	_clip_jump = pick_clip(_clips, "jump")
	_clip_gesture = pick_clip(_clips, "work")
	if _clip_gesture == "":
		_clip_gesture = pick_clip(_clips, "punch")
	_clip_down = pick_clip(_clips, "death")
	_body_kinds = choose_bodies(_clips, _walk_anim)
	_use_model = not _body_kinds.is_empty()
	if _use_model:
		var heaviest := 0
		for kd in _body_kinds:
			heaviest = maxi(heaviest, int(kd.get("surf", MODEL_PEDS_HEAVY)))
		# Corpo de 1-2 superficies custa 1 ou 2 desenhos; corpo modular custa 10.
		_vis_range = VIS_RANGE_LIGHT if heaviest <= 2 else VIS_RANGE_HEAVY
		peds_total = mini(peds_total, MODEL_PEDS if heaviest <= 2 else MODEL_PEDS_HEAVY)

	peds.clear()
	for k in peds_total:
		peds.append(spawn_ped(base_seed + k * 6151, k))

	if _use_model:
		_build_models()
	else:
		_build_boxes()
	_build_shadows()
	for i in peds.size():
		_place_one(peds[i], focus)

	update(0.0, focus, focus, Vector3.ZERO, 0.0, 12.0)


## Material da sombra de contato: mancha REDONDA e macia, feita com um gradiente
## radial. Com `albedo_color` sozinho (sem textura) o quad virava um retangulo
## cinza duro no chao, do tamanho de uma pessoa (B-60).
static func soft_shadow_material(alpha: float = 0.45) -> StandardMaterial3D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	g.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.50),
			Color(1, 1, 1, 0.0)])
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.98, 0.5)
	tex.width = 64
	tex.height = 64
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_texture = tex
	m.albedo_color = Color(0.0, 0.0, 0.0, alpha)
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


## Sombra de contato: UM MultiMesh de quad escuro para todas as pessoas (1
## desenho). Sem ela o pedestre le como adesivo colado no chao — na areia
## branca a sombra do sol, com o sol alto, fica pequena demais para ancorar.
func _build_shadows() -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2(1.55, 1.55)
	quad.orientation = PlaneMesh.FACE_Y
	quad.material = soft_shadow_material(0.45)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = quad
	mm.instance_count = peds_total
	_mm_shadow = MultiMeshInstance3D.new()
	_mm_shadow.name = "PedShadows"
	_mm_shadow.multimesh = mm
	_mm_shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_mm_shadow)


## Carrega um .glb; null se o arquivo nao existe ou nao importou.
static func load_scene(path: String) -> PackedScene:
	if not ResourceLoader.exists(path):
		return null
	var res: Resource = load(path)
	return res as PackedScene


## Todos os clipes de animacao de um .glb, por nome (o de caminhada vem de
## ped-walk.glb: os corpos da Quaternius nao trazem animacao nenhuma).
static func load_clips(path: String) -> Dictionary:
	var out := {}
	var scene := load_scene(path)
	if scene == null:
		return out
	var inst: Node = scene.instantiate()
	var ap := _find_anim(inst)
	if ap != null:
		for name in ap.get_animation_list():
			var a := ap.get_animation(String(name))
			if a != null:
				out[String(name)] = a
	inst.free()
	return out


## Nome do primeiro clipe que contenha `want` (walk, idle, run...).
static func pick_clip(clips: Dictionary, want: String) -> String:
	for name in clips.keys():
		if String(name).to_lower().contains(want):
			return String(name)
	return ""


## Fracao das trilhas de osso que apontam para um osso que EXISTE neste
## esqueleto. 1.0 = mesmo rig; perto de 0 = rigs diferentes, e o retarget nao
## teria efeito nenhum (o corpo fica em T-pose).
static func match_ratio(anim: Animation, bones: Dictionary) -> float:
	if anim == null:
		return 0.0
	var total := 0
	var hit := 0
	for ti in anim.get_track_count():
		var ty := anim.track_get_type(ti)
		if ty != Animation.TYPE_ROTATION_3D and ty != Animation.TYPE_POSITION_3D:
			continue
		total += 1
		if bones.has(_track_bone(anim, ti)):
			hit += 1
	return float(hit) / float(maxi(1, total))


## O corpo consegue receber essa animacao? Agora exige a MAIORIA das trilhas:
## antes bastava UMA (o "Root") e o corpo ia para a rua em T-pose (B-58).
static func can_retarget(body: Node3D, anim: Animation) -> bool:
	var sk := _find_skel(body)
	if sk == null or anim == null:
		return false
	return match_ratio(anim, _bone_names(sk)) >= MATCH_MIN


## Quanto o clipe MUDA entre o primeiro key e o meio/fim dele: giro (radianos)
## ou deslocamento (metros). E a prova que faltava junto com `match_ratio`:
## um clipe "parado" (keys iguais) tocaria para sempre sem mover ninguem, e o
## pedestre ficaria em T-pose deslizando pela rua (B-58).
## (Medir a pose no AnimationPlayer fora do laco principal nao funciona:
## `seek` nao aplica a pose antes do mixer ser processado, e da 0 sempre.)
static func clip_motion(anim: Animation) -> float:
	if anim == null:
		return 0.0
	var out := 0.0
	for ti in anim.get_track_count():
		var ty := anim.track_get_type(ti)
		var n := anim.track_get_key_count(ti)
		if n < 2:
			continue
		var a: Variant = anim.track_get_key_value(ti, 0)
		for k in [int(n * 0.5), n - 1]:
			var b: Variant = anim.track_get_key_value(ti, k)
			if ty == Animation.TYPE_ROTATION_3D:
				out = maxf(out, absf((a as Quaternion).angle_to(b as Quaternion)))
			elif ty == Animation.TYPE_POSITION_3D:
				out = maxf(out, (a as Vector3).distance_to(b as Vector3) * 2.0)
	return out


## Corpos que VALEM para a rua, em ordem de preferencia. Cada um passa por duas
## provas antes de entrar: a caminhada casa com os ossos dele (MATCH_MIN) e o
## clipe tem movimento de verdade (MOTION_MIN). O walker entra sempre, porque as
## animacoes vem no PROPRIO arquivo e casam 100%: e por ele que o jogo nunca
## fica sem gente que anda.
## Item: {path, scene, embedded, surf}
static func choose_bodies(clips: Dictionary, walk_name: String) -> Array:
	var kinds: Array = []
	if walk_name == "" or not clips.has(walk_name):
		return kinds
	var anim: Animation = clips[walk_name]
	if clip_motion(anim) < MOTION_MIN:
		return kinds
	for path in BODY_PATHS:
		var sc := load_scene(path)
		if sc == null:
			continue
		var probe: Node3D = sc.instantiate()
		var sk := _find_skel(probe)
		var ratio := 0.0
		if sk != null:
			ratio = match_ratio(anim, _bone_names(sk))
		probe.free()
		# Corpo de rig diferente nao recebe esta caminhada: entraria em T-pose.
		if ratio < MATCH_MIN:
			continue
		kinds.append({"path": path, "scene": sc, "embedded": false,
				"surf": scene_surfaces(sc)})
	var wsc := load_scene(ANIM_PATH)
	if wsc != null:
		kinds.append({"path": ANIM_PATH, "scene": wsc, "embedded": true,
				"surf": scene_surfaces(wsc)})
	return kinds


## Quantas superficies (desenhos por quadro) um corpo custa por pessoa.
static func scene_surfaces(scene: PackedScene) -> int:
	if scene == null:
		return 0
	var inst: Node = scene.instantiate()
	var n := 0
	for node in ModelProp.collect_meshes(inst):
		var mi := node as MeshInstance3D
		if mi != null and mi.mesh != null:
			n += mi.mesh.get_surface_count()
	inst.free()
	return n


## Copia a animacao trocando o caminho das trilhas pelo caminho do esqueleto
## DESTE corpo: os dois arquivos vem do mesmo rig, mas a hierarquia de nos pode
## ter outro nome. Trilhas que nao casam com um osso do corpo sao descartadas.
static func retarget(anim: Animation, skel_path: String, bones: Dictionary) -> Animation:
	var out := Animation.new()
	out.length = anim.length
	out.loop_mode = Animation.LOOP_LINEAR
	for ti in anim.get_track_count():
		var bone := _track_bone(anim, ti)
		if not bones.has(bone):
			continue
		var t := out.add_track(anim.track_get_type(ti))
		out.track_set_path(t, NodePath(skel_path + ":" + bone))
		out.track_set_interpolation_type(t, anim.track_get_interpolation_type(ti))
		var keys := anim.track_get_key_count(ti)
		for k in keys:
			out.track_insert_key(t, anim.track_get_key_time(ti, k), anim.track_get_key_value(ti, k))
	return out


static func _track_bone(anim: Animation, ti: int) -> String:
	return String(anim.track_get_path(ti).get_concatenated_subnames())


static func _bone_names(sk: Skeleton3D) -> Dictionary:
	var out := {}
	for b in sk.get_bone_count():
		out[String(sk.get_bone_name(b))] = true
	return out


## O carro do jogador atropelou o pedestre? Rapido o bastante e perto o bastante.
## Puro: o teste confere os limites sem cena.
static func car_hit(car_pos: Vector3, car_speed: float, ped_pos: Vector2) -> bool:
	if car_speed <= HIT_SPEED:
		return false
	return Vector2(car_pos.x - ped_pos.x, car_pos.z - ped_pos.y).length() < HIT_RADIUS


## Direcao da fuga: para LONGE de quem atirou/bateu (B-83). Puro: em cima do
## agressor (distancia zero) nao existe "para longe", e ele sai para o lado.
static func flee_dir(pos: Vector2, from: Vector2) -> Vector2:
	var away := pos - from
	if away.length_squared() < 0.000001:
		return Vector2(1.0, 0.0)
	return away.normalized()


## O golpe do jogador alcanca este ponto? Cone no plano XZ, com alcance em
## metros e abertura em radianos — a mesma conta do tiro na viatura. Puro.
static func cone_hit(from: Vector3, dir: Vector3, reach: float, cone: float,
		point: Vector3) -> bool:
	var d := Vector3(point.x - from.x, 0.0, point.z - from.z)
	var dist := d.length()
	if dist < 0.05 or dist > reach:
		return false
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length() < 0.01:
		return true
	return d.normalized().dot(flat.normalized()) >= cos(cone)


## Qual animacao o pedestre toca AGORA, em papeis: "down" (no chao), a ATIVIDADE
## dele ("phone", "talk", "sit", "work", "wait", "wave"...), "gesture", "run",
## "walk" ou "idle". Puro e testado: e aqui que se decide a vida dele, nao no
## meio da escrita de transformacoes.
## A atividade vale so para quem esta PARADO: quem anda usa o passo, senao o
## pedestre sairia atravessando a rua olhando o celular.
static func clip_for(down: bool, gesture: bool, moving: bool, sp: float,
		has_down: bool, has_gesture: bool, has_run: bool, has_walk: bool,
		act: String = "") -> String:
	if down and has_down:
		return "down"
	if moving:
		if sp >= RUN_FROM and has_run:
			return "run"
		if has_walk:
			return "walk"
		return "idle"
	if act != "":
		return act
	if gesture and has_gesture:
		return "gesture"
	return "idle"


## Com que velocidade o clipe toca para o corpo nao "patinar" no chao: o passo
## cobre ~1,4 m/s no compasso 1 e a corrida ~4,6 m/s.
static func clip_pace(role: String, sp: float) -> float:
	if role == "run":
		return clampf(sp / 4.6, 0.70, 2.00)
	if role == "walk":
		return clampf(sp / 1.40, 0.60, 1.80)
	return 1.0


## Quanto o corpo TOMBA ao ser atropelado (radianos no eixo do corpo). O arquivo
## dos pedestres so traz idle/walk/run — nao tem clipe de queda (o espelho do
## GitHub perdeu pulo/punch/work/death), entao a queda e feita por codigo: em
## 0,25 s o corpo vira de brucos e fica no chao ate levantar (B-64).
static func fall_pitch(down_left: float) -> float:
	var t := clampf((DOWN_TIME - down_left) / 0.25, 0.0, 1.0)
	return -PI * 0.5 * t


## Altura do esqueleto POSADO (pe ate a cabeca), no mundo. E a medida certa para
## escalar: o AABB da malha e o do bind pose e mente quando a animacao encolhe.
static func posed_height(sk: Skeleton3D) -> float:
	if sk == null or sk.get_bone_count() == 0:
		return 0.0
	var lo := INF
	var hi := -INF
	for b in sk.get_bone_count():
		var y: float = sk.get_bone_global_pose(b).origin.y
		lo = minf(lo, y)
		hi = maxf(hi, y)
	var sc := sk.global_transform.basis.get_scale().y if sk.is_inside_tree() else 1.0
	return maxf(0.0, (hi - lo) * sc)


## Pinta o corpo pela ALTURA do vertice: calca embaixo, camisa no meio, pele em
## cima. O corpo da Quaternius vem SEM textura (um material branco so), entao sem
## isso o pedestre e um manequim branco nu (B-60). Devolve true se pintou.
## `hair_c` com alpha > 0 (B-63) pinta o CABELO: o topo do cranio e a parte de
## tras da cabeca (o modelo olha para -Z, entao a nuca e z > 0); a frente da
## cabeca continua pele, senao o rosto vira uma mascara preta.
## Nao usa textura nem arquivo novo: a cor vai por vertice e o material usa a
## cor de vertice como albedo.
static func paint_body(mi: MeshInstance3D, skin_c: Color, shirt_c: Color,
		pants_c: Color, hair_c: Color = Color(0, 0, 0, 0)) -> bool:
	if mi == null or mi.mesh == null:
		return false
	var src := mi.mesh
	var out := ArrayMesh.new()
	var painted := false
	for s in src.get_surface_count():
		var arr := src.surface_get_arrays(s)
		if arr.size() < Mesh.ARRAY_MAX:
			continue
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		if verts.is_empty():
			continue
		var lo := INF
		var hi := -INF
		for v in verts:
			lo = minf(lo, v.y)
			hi = maxf(hi, v.y)
		var span := maxf(0.01, hi - lo)
		var cols := PackedColorArray()
		cols.resize(verts.size())
		for i in verts.size():
			var t := (verts[i].y - lo) / span
			var c := pants_c
			if t > 0.84:
				c = skin_c
				if hair_c.a > 0.0 and (t > 0.945 or (t > 0.86 and verts[i].z > 0.01)):
					c = hair_c
			elif t > 0.52:
				c = shirt_c
			cols[i] = c
		arr[Mesh.ARRAY_COLOR] = cols
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		painted = true
	if not painted:
		return false
	mi.mesh = out
	return true


## Um pedestre de verdade: corpo aprovado em choose_bodies() (a maioria e o
## corpo modular vestido; o que nao anda fica de fora) com as animacoes do
## ped-walk.glb quando o corpo nao traz as suas. Escala pela altura POSADA,
## apoio no chao pelo AABB e um tom leve por pessoa (sem tingir a pele).
func _build_models() -> void:
	_holders.clear()
	_anims.clear()
	_acts.clear()
	for i in peds.size():
		var p: Dictionary = peds[i]
		var kd: Dictionary = _body_kinds[i % _body_kinds.size()]
		var scene: PackedScene = kd["scene"]
		var embedded: bool = bool(kd["embedded"])
		var root := Node3D.new()
		root.name = "Ped%d" % i
		# Na arvore ANTES de montar os caminhos de osso (precisa de pai).
		add_child(root)
		var inst: Node3D = scene.instantiate()
		root.add_child(inst)
		var sk := _find_skel(inst)
		# O corpo e feito de VARIAS malhas (tronco, cabeca, bracos, pernas): todo
		# ajuste tem que valer para todas, senao sobra pedaco flutuando a distancia
		# (a visibilidade e por malha).
		var box: AABB = ModelProp.mesh_aabb(inst)
		var tone := 0.90 + 0.12 * float(i % 5) / 4.0
		for node in ModelProp.collect_meshes(inst):
			var mi := node as MeshInstance3D
			if mi == null:
				continue
			var base := mi.get_active_material(0) as BaseMaterial3D
			# Corpo SEM textura (o walker da Quaternius): pinta por altura — pele,
			# camisa e calca por pessoa. Sem isso ele sai um manequim branco nu.
			var paint := base == null or base.albedo_texture == null
			if paint:
				if paint_body(mi, p["skin"], p["shirt"], p["pants"]):
					var mat := StandardMaterial3D.new()
					mat.vertex_color_use_as_albedo = true
					mat.vertex_color_is_srgb = false
					mat.albedo_color = Color(tone, tone, tone)
					mat.roughness = 0.92
					mat.metallic_specular = 0.1
					mi.material_override = mat
			elif base != null:
				var tint := base.duplicate() as BaseMaterial3D
				if tint != null:
					tint.albedo_color = Color(tone, tone, tone).lerp(p["shirt"], 0.16)
					mi.material_override = tint
			mi.visibility_range_end = _vis_range
			mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		# Animacao (B-58). Corpo que ja traz as animacoes no PROPRIO arquivo usa o
		# AnimationPlayer dele: nenhum retarget, nenhuma chance de T-pose. Corpo
		# modular (sem animacao) recebe uma copia retargetada dos clipes.
		var ap: AnimationPlayer = null
		if embedded:
			ap = _find_anim(inst)
		else:
			ap = AnimationPlayer.new()
			ap.name = "PedAnim"
			inst.add_child(ap)
			if sk != null:
				var skel_path := String(inst.get_path_to(sk))
				var bones := _bone_names(sk)
				for cname in _clips.keys():
					var a := retarget(_clips[cname], skel_path, bones)
					if a.get_track_count() > 0:
						# Godot 4: o clipe entra na BIBLIOTECA do player (o
						# `add_animation(nome, clipe)` do Godot 3 nao existe mais
						# e abortava esta montagem em silencio — B-82).
						BoneAnim.add_clip(ap, String(cname), a)
		var k := 1.0
		if not box.has_volume():
			box = AABB(Vector3(-0.3, 0.0, -0.3), Vector3(0.6, 1.8, 0.6))
		# Clipes de UMA vez so (gesto, queda, pulo) ficam em LOOP_NONE: em loop, o
		# gesto viraria uma dancinha eterna e a queda levantaria sozinha (B-64).
		if ap != null:
			for role in ["gesture", "down", "jump"]:
				var nm := _clip_name(role)
				if nm != "" and ap.has_animation(StringName(nm)):
					var an := ap.get_animation(StringName(nm))
					if an != null:
						an.loop_mode = Animation.LOOP_NONE
		var walk_nm := StringName(_walk_anim)
		var plays: bool = ap != null and ap.has_animation(walk_nm)
		# Escala: 1) posa a caminhada, 2) mede o esqueleto posado, 3) aplica.
		if plays:
			var length := maxf(0.2, ap.get_animation(walk_nm).length)
			ap.play(walk_nm)
			ap.seek(fposmod(float(i) * 0.13, length), true)
			ap.speed_scale = 1.0
		var posed := posed_height(sk)
		var h := posed / BONE_EXTENT if posed > 0.3 else maxf(0.5, box.size.y)
		k = MODEL_HEIGHT / maxf(0.5, h)
		inst.scale = Vector3.ONE * k
		# Apoio no chao: o ponto mais baixo da malha vai para y = 0.
		inst.position = Vector3(-box.get_center().x, -box.position.y, -box.get_center().z) * k
		_anims.append(ap if plays else null)
		_acts.append(_install_activities(ap, sk, inst, String(kd["path"])))
		_holders.append(root)


## Instala os clipes de ATIVIDADE (B-82) no AnimationPlayer de um corpo e devolve
## {papel: nome do clipe} do que este esqueleto aceitou. O trabalho e pago UMA vez
## por corpo: os clipes vao para `_act_cache` e sao compartilhados por todas as
## pessoas que usam aquele corpo (Animation e recurso, nao tem estado por dono).
func _install_activities(ap: AnimationPlayer, sk: Skeleton3D, inst: Node3D,
		body_path: String) -> Dictionary:
	var out := {}
	act_note = "atividades: sem AnimationPlayer"
	if ap == null:
		return out
	act_note = "atividades: sem esqueleto"
	if sk == null:
		return out
	act_note = "atividades: sem caminho para o esqueleto"
	var skel_path := anim_skel_path(ap, inst)
	if skel_path == "":
		return out
	act_note = "atividades: caminho '%s'" % skel_path
	var key := body_path + "|" + skel_path + "|" + str(sk.get_bone_count())
	var clips: Dictionary = _act_cache.get(key, {})
	if clips.is_empty():
		for kind in BoneAnim.NPC_ACTIVITIES:
			var a: Animation = BoneAnim.build(String(kind), sk, skel_path)
			act_note = "atividades: montando '%s' (%s)" % [
				kind, "nulo" if a == null else str(a.get_track_count())]
			if a != null and a.get_track_count() > 0:
				clips[String(kind)] = a
		_act_cache[key] = clips
	act_note = "atividades: %d clipes montados" % clips.size()
	for kind in clips.keys():
		var nm := "act_" + String(kind)
		act_note = "atividades: instalando '%s'" % nm
		if BoneAnim.add_clip(ap, nm, clips[kind]):
			out[String(kind)] = nm
	act_note = "atividades: %d clipes em '%s'" % [out.size(), skel_path]
	return out


static func _find_mesh(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n as MeshInstance3D
	for c in n.get_children():
		var f := _find_mesh(c)
		if f != null:
			return f
	return null


## Prefixo das trilhas de animacao: o caminho do esqueleto relativo a raiz do
## AnimationPlayer (o mesmo que o retarget() sempre usou). Vale para os corpos do
## mundo E para o modelo do protagonista, que tem o proprio AnimationPlayer.
static func anim_skel_path(ap: AnimationPlayer, body: Node) -> String:
	if ap == null or body == null:
		return ""
	var sk := _find_skel(body)
	if sk == null:
		return ""
	var root: Node = ap.get_node_or_null(ap.root_node)
	if root == null:
		root = ap.get_parent()
	if root == null:
		root = body
	return String(root.get_path_to(sk))


static func _find_skel(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n as Skeleton3D
	for c in n.get_children():
		var f := _find_skel(c)
		if f != null:
			return f
	return null


static func _find_anim(n: Node) -> AnimationPlayer:
	if n is AnimationPlayer:
		return n as AnimationPlayer
	for c in n.get_children():
		var f := _find_anim(c)
		if f != null:
			return f
	return null


## Caixas coloridas (reserva): 3 MultiMesh para todos, com as pernas girando no
## quadril. So e usada quando o modelo nao carrega.
func _build_boxes() -> void:
	_mm_body = _make_mm("PedBodies", body_mesh(), peds_total)
	_mm_skin = _make_mm("PedSkin", skin_mesh(), peds_total)
	_mm_legs = _make_mm("PedLegs", leg_mesh(), peds_total * 2)
	for i in peds.size():
		var p: Dictionary = peds[i]
		_mm_body.multimesh.set_instance_color(i, p["shirt"])
		_mm_skin.multimesh.set_instance_color(i, p["skin"])
		for side in 2:
			_mm_legs.multimesh.set_instance_color(i * 2 + side, p["pants"])


func _make_mm(nm: String, mesh: Mesh, count: int) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = count
	var mmi := MultiMeshInstance3D.new()
	mmi.name = nm
	mmi.multimesh = mm
	mmi.material_override = _mat
	add_child(mmi)
	return mmi


## Um passo: mantem a vizinhanca povoada, anda cada pedestre e reescreve as
## transformacoes. `car_speed` > 0 liga o panico de atravessia.
func update(delta: float, focus: Vector3 = Vector3.ZERO, player_pos: Vector3 = Vector3.ZERO,
		car_pos: Vector3 = Vector3.ZERO, car_speed: float = 0.0, hour: float = 12.0) -> void:
	_clock += delta
	if focus != Vector3.ZERO:
		_follow(focus, delta)
	for p in peds:
		_step(p, delta, player_pos, car_pos, car_speed)
	# De madrugada a rua esvazia (os primeiros `n` continuam em cena).
	_visible = maxi(4, int(round(float(peds_total) * life_fraction(hour))))
	if _use_model:
		_write_models()
	else:
		_write_boxes()
	_write_shadows()


## Apavora quem esta a `radius` metros de `at` (B-83): a rua corre para longe
## de onde houve o tiro ou o soco. Devolve quantas pessoas entraram em panico —
## o main usa o numero para saber que a cidade reagiu. Balconista nao abandona o
## balcao (ele nao esta na rua).
func scare(at: Vector3, radius: float, secs: float = FLEE_TIME) -> int:
	var from := Vector2(at.x, at.z)
	var r := maxf(1.0, radius)
	var n := 0
	for p in peds:
		if int(p["kind"]) == KIND_SHOP:
			continue
		var pos: Vector2 = p["pos"]
		if Vector2(pos.x - from.x, pos.y - from.y).length() > r:
			continue
		p["flee_from"] = from
		p["flee_until"] = _clock + maxf(0.5, secs)
		p["kind"] = KIND_FLEE
		p["activity"] = ""
		p["gesture_until"] = -1.0
		p["wait"] = 0.0
		n += 1
	return n


## O golpe do jogador acerta o civil mais proximo dentro do cone e derruba ele
## (B-83). Devolve {} quando nao ha ninguem na frente, ou
## {"hit": true, "pos": Vector3, "index": int}.
func punch_nearest(from: Vector3, dir: Vector3, reach: float, cone: float) -> Dictionary:
	var best := -1
	var best_d := reach
	var best_pos := Vector3.ZERO
	for i in peds.size():
		# So quem esta em cena (a rua esvazia de madrugada) e nao esta no chao.
		if i >= _visible:
			continue
		var p: Dictionary = peds[i]
		if int(p["kind"]) == KIND_SHOP:
			continue
		if float(p["down_until"]) > _clock:
			continue
		var pos: Vector2 = p["pos"]
		var point := Vector3(pos.x, Cfg.surface_at(pos.x, pos.y), pos.y)
		if not cone_hit(from, dir, best_d, cone, point):
			continue
		var dist := Vector2(point.x - from.x, point.z - from.z).length()
		if dist > best_d:
			continue
		best = i
		best_d = dist
		best_pos = point
	if best < 0:
		return {}
	var hit: Dictionary = peds[best]
	hit["down_until"] = _clock + DOWN_TIME
	hit["flee_until"] = -1.0
	hit["gesture_until"] = -1.0
	hit["activity"] = ""
	hit["kind"] = KIND_WALK
	hit["wait"] = 0.0
	return {"hit": true, "pos": best_pos, "index": best}


## Quem ficou longe demais volta para perto (a cidade nao pode ficar vazia
## quando o jogador atravessa a cidade de carro).
func _follow(focus: Vector3, delta: float) -> void:
	_follow_t -= delta
	if _follow_t > 0.0:
		return
	_follow_t = 0.7
	for p in peds:
		var pos: Vector2 = p["pos"]
		if Vector2(pos.x - focus.x, pos.y - focus.z).length() > RESPAWN_FAR:
			_place_one(p, focus)


## Poe o pedestre no lugar dele: BALCONISTA vai para dentro de uma loja (atras
## do balcao, olhando para a rua); o resto vai para a calcada ou a praia. Sem
## loja por perto, o balconista vira pedestre comum em vez de ficar perdido.
func _place_one(p: Dictionary, focus: Vector3) -> void:
	p["activity"] = ""
	# Quem volta para perto do jogador nao volta apavorado (B-83): o respawn e o
	# fim do susto, senao a cidade inteira correria depois de um tiro so.
	p["flee_until"] = -1.0
	if bool(p.get("shop", false)) and streamer != null:
		var spots: Array = streamer.shops_near(focus, RESPAWN_FAR)
		if not spots.is_empty():
			var d: Dictionary = spots[int(p["index"]) % spots.size()]
			var c: Vector3 = d["stand"]
			p["pos"] = Vector2(c.x, c.z)
			p["target"] = p["pos"]
			p["kind"] = KIND_SHOP
			p["yaw"] = facing_yaw(d["facing"])
			p["down_until"] = -1.0
			p["gesture_until"] = -1.0
			p["wait"] = 0.0
			return
	place_ped(p, focus, RESPAWN_NEAR, RESPAWN_FAR)


func _step(p: Dictionary, dt: float, player_pos: Vector3, car_pos: Vector3,
		car_speed: float) -> void:
	# No chao (atropelado): nao anda, nao desvia, nao espera — so levanta quando
	# o tempo passa. Quem decide o clipe e `_write_models` (queda).
	if float(p["down_until"]) > _clock:
		return
	# Carro do jogador em cima: cai. So acontece se o modelo tem clipe de queda.
	if _clip_down != "" and car_hit(car_pos, car_speed, p["pos"]):
		p["down_until"] = _clock + DOWN_TIME
		p["gesture_until"] = -1.0
		p["kind"] = KIND_WALK
		p["wait"] = 0.0
		return
	# Apavorado (B-83): corre para longe de onde houve o tiro ou o soco. O
	# panico passa sozinho; quem levou o golpe fica no chao primeiro (o
	# `down_until` acima e checado antes).
	if int(p["kind"]) == KIND_FLEE:
		_step_flee(p, dt)
		return
	var kind: int = p["kind"]
	if kind == KIND_SHOP:
		# Balconista (B-66): plantado atras do balcao, olhando para a rua, com
		# gestos de tempos em tempos. Nao anda, nao atravessa, nao foge.
		_shop_stand(p)
		return
	if kind == KIND_WAIT:
		_dodge(p, player_pos)
		_step_wait(p, dt)
		return
	if kind == KIND_IDLE:
		# Quem esta SENTADO nao desvia: sair da frente sentado viraria um
		# deslize pelo chao (B-82).
		if String(p.get("activity", "")) != "sit":
			_dodge(p, player_pos)
		var rng: RandomNumberGenerator = p["rng"]
		# Quem para nao fica estátua: de tempos em tempos gesticula (olhar o
		# celular, falar com alguem) com o clipe "work"/"punch" do modelo.
		if _clip_gesture != "" and _clock > float(p["gesture_next"]):
			p["gesture_until"] = _clock + GESTURE_TIME
			p["gesture_next"] = _clock + rng.randf_range(6.0, 16.0)
		var left: float = float(p["wait"]) - dt
		p["wait"] = left
		if left <= 0.0:
			_next_target(p)
		return

	var pos: Vector2 = p["pos"]
	var target: Vector2 = p["target"]
	var to := target - pos
	var dist := to.length()
	if dist < 0.12:
		_arrive(p)
		return
	var dir := to / dist
	var speed: float = p["speed"]
	if kind == KIND_CROSS and car_speed > 1.5:
		# Carro em cima: corre. Atravessar correndo e o esporte local.
		if Vector2(car_pos.x - pos.x, car_pos.z - pos.y).length() < CAR_PANIC:
			speed *= RUN_PANIC
	var step := minf(speed * dt, dist)
	pos += dir * step
	p["pos"] = pos
	p["phase"] = float(p["phase"]) + speed * dt * 4.2
	p["yaw"] = lerp_angle(float(p["yaw"]), facing_yaw(dir), minf(1.0, 8.0 * dt))
	_dodge(p, player_pos)


## Balconista parado atras do balcao: so o gesto de tempos em tempos (o mesmo
## clipe de gesto dos que esperam na calcada).
func _shop_stand(p: Dictionary) -> void:
	if _clip_gesture == "" or _clock <= float(p["gesture_next"]):
		return
	var rng: RandomNumberGenerator = p["rng"]
	p["gesture_until"] = _clock + GESTURE_TIME
	p["gesture_next"] = _clock + rng.randf_range(8.0, 20.0)


## Sai da frente do jogador em vez de deixar ele atravessar a pessoa.
func _dodge(p: Dictionary, player_pos: Vector3) -> void:
	if player_pos == Vector3.ZERO:
		return
	var pos: Vector2 = p["pos"]
	var away := Vector2(pos.x - player_pos.x, pos.y - player_pos.z)
	var away_len := away.length()
	if away_len < DODGE_RADIUS and away_len > 0.01:
		p["pos"] = pos + away / away_len * (DODGE_RADIUS - away_len) * 0.5


## Fuga (B-83): corre para longe de `flee_from` ate o panico passar. Nao entra
## na agua: se o rumo da fuga cair no mar, ele vira de lado e segue pela areia.
func _step_flee(p: Dictionary, dt: float) -> void:
	if _clock >= float(p["flee_until"]):
		# Passou o susto: volta a rotina (o proximo canto da quadra).
		p["flee_until"] = -1.0
		_next_target(p)
		return
	var pos: Vector2 = p["pos"]
	var from: Vector2 = p["flee_from"]
	var dir := flee_dir(pos, from)
	var step := FLEE_SPEED * dt
	var ahead := pos + dir * step
	if Cfg.height_at(ahead.x, ahead.y) < Cfg.MIN_WADE_DEPTH:
		ahead = pos + dir.rotated(PI * 0.5) * step
	ahead.x = clampf(ahead.x, 12.0, Cfg.WORLD_MAX.x - 12.0)
	ahead.y = clampf(ahead.y, Cfg.WORLD_MIN.y + 6.0, Cfg.WORLD_MAX.y - 6.0)
	p["pos"] = ahead
	p["phase"] = float(p["phase"]) + FLEE_SPEED * dt * 4.2
	p["yaw"] = lerp_angle(float(p["yaw"]), facing_yaw(dir), minf(1.0, 10.0 * dt))


## Parado no canto esperando o sinal. Quando a via abre, atravessa; se demorar
## demais, desiste e segue pela calcada (ninguem fica plantado para sempre).
func _step_wait(p: Dictionary, dt: float) -> void:
	var left: float = float(p["wait"]) - dt
	p["wait"] = left
	p["waited"] = float(p["waited"]) + dt
	if left > 0.0:
		return
	if can_cross(p["block"], int(p["corner"]), bool(p["cross_x"]), _clock):
		p["kind"] = KIND_CROSS
		p["target"] = p["cross_to"]
		return
	if float(p["waited"]) > GIVE_UP:
		_next_target(p)


func _arrive(p: Dictionary) -> void:
	var rng: RandomNumberGenerator = p["rng"]
	if int(p["kind"]) == KIND_CROSS:
		# Do outro lado da rua: a quadra e o canto mudam.
		p["block"] = p["pending_block"]
		p["corner"] = p["pending_corner"]
		_next_target(p)
		return
	if int(p["mode"]) == MODE_BEACH:
		# Na praia: caminha e as vezes para para olhar o mar.
		if rng.randf() < 0.18:
			p["kind"] = KIND_IDLE
			p["activity"] = activity_for(MODE_BEACH, rng.randf())
			p["wait"] = rng.randf_range(3.0, 9.0)
		else:
			_next_target(p)
		return
	if rng.randf() < IDLE_CHANCE:
		p["kind"] = KIND_IDLE
		p["activity"] = activity_for(MODE_BLOCK, rng.randf())
		p["wait"] = rng.randf_range(2.5, 7.0)
		return
	if rng.randf() < CROSS_CHANCE:
		var along_x := rng.randf() < 0.5
		var ct := cross_target(p["block"], int(p["corner"]), along_x)
		var nb: Vector2i = ct[0]
		if valid_block(nb):
			p["cross_x"] = along_x
			p["cross_to"] = ct[2]
			p["pending_block"] = nb
			p["pending_corner"] = int(ct[1])
			p["kind"] = KIND_WAIT
			p["wait"] = rng.randf_range(0.8, 2.6)
			p["waited"] = 0.0
			return
	_next_target(p)


func _next_target(p: Dictionary) -> void:
	p["kind"] = KIND_WALK
	p["activity"] = ""
	if int(p["mode"]) == MODE_BEACH:
		p["target"] = beach_goal(p)
		return
	var k := next_corner(int(p["corner"]), bool(p["clockwise"]))
	p["corner"] = k
	p["target"] = corner(p["block"], k)


## Poe a sombra de contato sob os pes de quem esta em cena (1 desenho para todos).
func _write_shadows() -> void:
	if _mm_shadow == null:
		return
	var n := mini(_visible, peds.size())
	_mm_shadow.multimesh.visible_instance_count = n
	for i in n:
		var pos: Vector2 = peds[i]["pos"]
		var y := Cfg.surface_at(pos.x, pos.y)
		_mm_shadow.multimesh.set_instance_transform(i,
				Transform3D(Basis.IDENTITY, Vector3(pos.x, y + 0.06, pos.y)))


## Modelo animado: posiciona o no de cada pessoa, aponta para onde ela anda e
## regula a animacao de caminhada pela pressa. Parado, o passo CONGELA (senao a
## pessoa fica marchando no lugar enquanto espera o sinal).
func _write_models() -> void:
	for i in _holders.size():
		var root: Node3D = _holders[i]
		var vis := i < _visible
		root.visible = vis
		if not vis:
			continue
		var p: Dictionary = peds[i]
		var pos: Vector2 = p["pos"]
		var down := float(p["down_until"]) > _clock
		var kind: int = p["kind"]
		# Fugir tambem e andar — e correndo (B-83): o clipe e o compasso seguem
		# a velocidade da FUGA, senao as pernas patinam no chao.
		var moving := kind == KIND_WALK or kind == KIND_CROSS or kind == KIND_FLEE
		var sp := FLEE_SPEED if kind == KIND_FLEE else float(p["speed"])
		# Atividade (B-82): o que a pessoa FAZ parada ali. Esperar o sinal e o
		# balconista tem atividade propria; quem anda ou esta no chao nao tem.
		var acts := {}
		if i < _acts.size():
			acts = _acts[i]
		var act := ""
		if not moving and not down:
			if kind == KIND_WAIT:
				act = "wait"
			elif kind == KIND_SHOP:
				act = "work"
			else:
				act = String(p.get("activity", ""))
		if act != "" and not acts.has(act):
			act = ""
		var y := Cfg.surface_at(pos.x, pos.y)
		if act == "sit":
			y -= SIT_DROP
		root.position = Vector3(pos.x, y, pos.y)
		# Quem espera OLHA em volta: um giro lento de +/-12 graus no corpo. Sem
		# isso o pedestre parado parece um poste, mesmo com o clipe de parado.
		var look := 0.0
		if not moving and not down:
			look = sin(_clock * 0.55 + float(i) * 2.1) * 0.21
		root.rotation = Vector3(0.0, float(p["yaw"]) + look, 0.0)
		# Atropelado: tomba de brucos (o arquivo nao tem clipe de queda).
		if down:
			root.rotate_object_local(Vector3.RIGHT, fall_pitch(float(p["down_until"]) - _clock))
		root.scale = Vector3.ONE * float(p["scale"])
		var ap: AnimationPlayer = _anims[i]
		if ap == null:
			continue
		# Vida (B-64/B-82): atropelado, na atividade, gesticulando, correndo ou
		# andando — quem decide e uma funcao pura, e a troca de clipe e SUAVE.
		var role := clip_for(down, float(p["gesture_until"]) > _clock, moving,
				sp, _clip_down != "", _clip_gesture != "",
				_clip_run != "", _walk_anim != "", act)
		var nm := _clip_name(role, acts)
		if nm == "":
			continue
		if down:
			# No chao: congela o passo (o corpo deitado nao pode marchar).
			ap.speed_scale = 0.0
			continue
		var once := role == "gesture"
		_play_on(ap, nm, clip_pace(role, sp),
				BLEND_ONCE if once else BLEND_WALK)


## Nome do clipe de um papel ("idle", "walk", "run", "gesture", "down" e as
## atividades de B-82, que vem do dicionario do corpo em `acts`).
func _clip_name(role: String, acts: Dictionary = {}) -> String:
	if acts.has(role):
		return String(acts[role])
	match role:
		"walk":
			return _walk_anim
		"run":
			return _clip_run
		"gesture":
			return _clip_gesture
		"down":
			return _clip_down
		"jump":
			return _clip_jump
		_:
			return _idle_anim


## Troca (ou mantem) o clipe com transicao suave. `blend` em segundos.
func _play_on(ap: AnimationPlayer, nm: String, spd: float, blend: float) -> void:
	if nm == "":
		return
	if ap.current_animation == StringName(nm):
		ap.speed_scale = spd
		return
	ap.play(StringName(nm), blend)
	ap.speed_scale = spd


## Escreve as instancias das caixas: corpo e cabeca usam a MESMA transformacao
## (mesma origem, pe no chao); cada perna e uma instancia girada no quadril.
func _write_boxes() -> void:
	if _mm_body == null:
		return
	var n := mini(_visible, peds.size())
	_mm_body.multimesh.visible_instance_count = n
	_mm_skin.multimesh.visible_instance_count = n
	_mm_legs.multimesh.visible_instance_count = n * 2
	# Escreve TODOS (inclusive os que estao fora de cena hoje): assim a caixa de
	# visibilidade do MultiMesh fica do tamanho certo e nao sobra instancia
	# parada na origem do mundo.
	for i in peds.size():
		var p: Dictionary = peds[i]
		var pos: Vector2 = p["pos"]
		var y := Cfg.surface_at(pos.x, pos.y)
		var sc: float = p["scale"]
		var kind: int = p["kind"]
		var moving := kind == KIND_WALK or kind == KIND_CROSS or kind == KIND_FLEE
		var ph: float = p["phase"]
		var swing := sin(ph) * 0.55 if moving else 0.0
		var bob := absf(sin(ph * 2.0)) * 0.035 * sc if moving else 0.0
		var basis := Basis(Vector3.UP, float(p["yaw"])).scaled(Vector3.ONE * sc)
		var root := Vector3(pos.x, y + bob, pos.y)
		var xf := Transform3D(basis, root)
		_mm_body.multimesh.set_instance_transform(i, xf)
		_mm_skin.multimesh.set_instance_transform(i, xf)
		for side in 2:
			var s := 0.0
			if moving:
				s = swing if side == 0 else -swing
			var hip_x := -0.11 if side == 0 else 0.11
			var leg_xf := Transform3D(basis * Basis(Vector3.RIGHT, s),
					root + basis * Vector3(hip_x, HIP_Y, 0.0))
			_mm_legs.multimesh.set_instance_transform(i * 2 + side, leg_xf)


func describe() -> String:
	var keepers := 0
	for p in peds:
		if int(p["kind"]) == KIND_SHOP:
			keepers += 1
	if _use_model:
		return "pedestres: %d pessoas (%d balconistas) com corpo CC0 Quaternius (1 desenho cada) - clipes: %s%s" % [
			_visible, keepers, _roles_text(), _acts_text()]
	return "pedestres: %d pessoas em caixas (3 desenhos por quadro) - modelo nao carregou" % _visible


## Quais ATIVIDADES (B-82) foram construidas para os corpos que estao na rua.
func _acts_text() -> String:
	for d in _acts:
		var acts: Dictionary = d
		if acts.is_empty():
			continue
		var parts := PackedStringArray()
		for k in acts.keys():
			parts.append(String(k))
		parts.sort()
		return " + atividades: " + " ".join(parts)
	# Sem atividade: a nota diz POR QUE (sem player, sem esqueleto, sem caminho).
	return " + " + act_note


## Quais animacoes estao de fato em uso (as que faltaram aparecem com "-").
func _roles_text() -> String:
	var parts: PackedStringArray = []
	for pair in [["parado", _idle_anim], ["andar", _walk_anim], ["correr", _clip_run],
			["gesto", _clip_gesture], ["queda", _clip_down]]:
		var nm := String(pair[1])
		parts.append(String(pair[0]) if nm != "" else "-" + String(pair[0]))
	return " ".join(parts)
