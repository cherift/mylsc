/**
 * Client de l'OpenAPI officielle WhatsGPS (https://www.whatsgps.com, chemins `/xxx.do`).
 * Documentation : https://s.apifox.cn/0a77a3c4-5e32-485f-9242-9375db76d12b
 *
 * Quotas du compte (WhatsGPS_OpenAPI.xlsx) : 5 000 appels/jour tous endpoints
 * confondus, 1 appel/s, 2 500/jour par endpoint « avancé », login au plus 1 fois
 * par minute. Le client sérialise donc les appels (≥ 1,5 s d’écart) et réutilise
 * le jeton jusqu'à son expiration.
 *
 * Sécurité : le jeton et les clés restent en mémoire de l'instance. Ils ne doivent
 * jamais être écrits dans Firestore (la règle temporaire `match /{document=**}`
 * rend toutes les collections lisibles par tout utilisateur connecté).
 */

import {
  CarAllMessage,
  CarGroupDto,
  CarStatusDto,
  MonitorCar,
  MonitorCarGroup,
  WhatsGpsAlarm,
  WhatsGpsEnvelope,
  WhatsGpsFence,
  WhatsGpsLogin,
  WhatsGpsMileage,
  WhatsGpsMileageDay,
} from "./types";

export const WHATSGPS_BASE_URL = "https://www.whatsgps.com";
const REQUEST_TIMEOUT_MS = 15_000;
/** Marge avant l'expiration du JWT à laquelle on se reconnecte. */
const TOKEN_REFRESH_MARGIN_MS = 10 * 60_000;
/** « Login : 1 appel par minute maximum ». */
const MIN_LOGIN_INTERVAL_MS = 61_000;
/** 1 appel/s : marge suffisante (1,1 s provoquait des « QPS exceeded » juste après le login). */
const MIN_CALL_INTERVAL_MS = 1_500;
/** L'inventaire (noms, plaques, groupes) change rarement : 2 appels par heure. */
const INVENTORY_TTL_MS = 60 * 60_000;
/** Coordonnées « Google » = WGS-84 hors de Chine. Sans ce paramètre : Baidu (BD-09). */
const MAP_TYPE_WGS84 = "2";

export interface WhatsGpsCredentials {
  user: string;
  password: string;
  /** X-App-Key délivrée par WhatsGPS */
  appKey: string;
  /** X-Secret-Key délivrée par WhatsGPS */
  secretKey: string;
}

export type WhatsGpsErrorKind = "auth" | "token" | "quota" | "qps" | "loginRate" | "forbidden" | "network" | "api";

export class WhatsGpsError extends Error {
  constructor(
    message: string,
    readonly kind: WhatsGpsErrorKind,
    readonly httpStatus?: number,
    readonly code?: string,
  ) {
    super(message);
    this.name = "WhatsGpsError";
  }
}

/** Appelé à chaque requête envoyée (compteur de quota). Ne doit pas lever d'erreur. */
export type CallHook = (endpoint: string) => void;

interface Session {
  token: string;
  expiresAt: number;
  userId: string;
  entId: string;
}

export class WhatsGpsClient {
  private session: Session | null = null;
  private loginInFlight: Promise<Session> | null = null;
  private lastLoginAt = 0;
  private queue: Promise<unknown> = Promise.resolve();
  private lastCallAt = 0;
  private inventory: { at: number; cars: Map<string, CarAllMessage>; groups: MonitorCarGroup[] } | null = null;

  private readonly creds: WhatsGpsCredentials;

  constructor(
    creds: WhatsGpsCredentials,
    private readonly onCall: CallHook = () => undefined,
  ) {
    // Espaces et retours à la ligne copiés avec les valeurs
    this.creds = {
      user: creds.user.trim(),
      password: creds.password.trim(),
      appKey: creds.appKey.trim(),
      secretKey: creds.secretKey.trim(),
    };
    for (const [k, v] of Object.entries(this.creds)) {
      if (!v) throw new WhatsGpsError(`Configuration WhatsGPS incomplète : ${k} manquant`, "auth");
      if (/[^\x20-\x7e]/.test(v) && k !== "password" && k !== "user") {
        throw new WhatsGpsError(`Configuration WhatsGPS : ${k} contient un caractère invisible ou non ASCII`, "auth");
      }
    }
  }

  async userId(): Promise<string> {
    return (await this.getSession()).userId;
  }

  async entId(): Promise<string> {
    return (await this.getSession()).entId;
  }

  // ---------------------------------------------------------------------------
  // Endpoints
  // ---------------------------------------------------------------------------

  /** Groupes avec compteurs et inventaire des balises (`structure/getCarGroup.do`). */
  async getMonitorCarGroups(force = false): Promise<MonitorCarGroup[]> {
    return (await this.getInventory(force)).groups;
  }

  /**
   * Toutes les balises avec leur dernier état : positions (`carStatus/getByUserId.do`,
   * chaque minute) fusionnées avec l'inventaire (noms, plaques, groupes, mis en cache 1 h).
   */
  async getMonitorCars(): Promise<MonitorCar[]> {
    const statuses = await this.getCarStatuses();

    let inventory = await this.getInventory();
    // Balise inconnue de l'inventaire (ajoutée dans la console) : on le rafraîchit une fois.
    if ((statuses ?? []).some((s) => s.carId !== undefined && !inventory.cars.has(String(s.carId)))) {
      if (Date.now() - inventory.at > 5 * 60_000) inventory = await this.getInventory(true);
    }

    const byId = new Map<string, MonitorCar>();
    for (const [carId, car] of inventory.cars) {
      byId.set(carId, toMonitorCar(car, car.carStatus));
    }
    for (const status of statuses ?? []) {
      if (status.carId === undefined) continue;
      const carId = String(status.carId);
      const car = inventory.cars.get(carId);
      byId.set(carId, toMonitorCar(car ?? { carId, imei: status.imei }, status));
    }
    return [...byId.values()];
  }

  /** État brut de toutes les balises du compte (`carStatus/getByUserId.do`). */
  async getCarStatuses(): Promise<CarStatusDto[]> {
    const userId = await this.userId();
    const data = await this.request<CarStatusDto[]>("carStatus/getByUserId.do", {
      targetUserId: userId,
      mapType: MAP_TYPE_WGS84,
    });
    return data ?? [];
  }

  /** Kilométrage du jour et total d'une balise (`position/mileageSta.do`, en mètres). */
  async getMileage(carId: string): Promise<WhatsGpsMileage> {
    return this.request<WhatsGpsMileage>("position/mileageSta.do", { carId });
  }

  /** Statistiques par jour (`position/mileageStaByDay.do`) ; bornes en UTC. */
  async getMileageByDay(carId: string, startUtc: Date, endUtc: Date): Promise<WhatsGpsMileageDay[]> {
    const data = await this.request<WhatsGpsMileageDay[]>("position/mileageStaByDay.do", {
      carId,
      startTime: formatUtc(startUtc),
      endTime: formatUtc(endUtc),
    });
    return data ?? [];
  }

  /**
   * Page d'alarmes (`carAlarm/getAllByPage.do`), les plus récentes d'abord.
   * `since` : borne basse en UTC (format `yyyy-MM-dd HH:mm:ss`).
   */
  async getAlarms(pageNum: number, pageSize: number, since?: Date): Promise<WhatsGpsAlarm[]> {
    const query: Record<string, string> = {
      pageNO: String(pageNum),
      rowCount: String(pageSize),
      mapType: MAP_TYPE_WGS84,
    };
    if (since) {
      query.startTime = formatUtc(since);
      query.endTime = formatUtc(new Date(Date.now() + 60_000));
    }
    const data = await this.request<WhatsGpsAlarm[]>("carAlarm/getAllByPage.do", query);
    return data ?? [];
  }

  /** Zones (géoclôtures) créées dans le portail (`carFence/getByUserId.do`, lecture seule). */
  async getFences(): Promise<WhatsGpsFence[]> {
    const data = await this.request<WhatsGpsFence[]>("carFence/getByUserId.do", { mapType: MAP_TYPE_WGS84 });
    return Array.isArray(data) ? data : [];
  }

  // ---------------------------------------------------------------------------
  // Inventaire
  // ---------------------------------------------------------------------------

  /**
   * Inventaire mis en cache 1 h (2 appels) :
   *  - `structure/getCarGroup.do` → `{ cars: [...], groups: [...] }` : noms et compteurs
   *    des groupes (les `cars` ne couvrent que le groupe par défaut, vérifié au probe) ;
   *  - `car/getByUserId.do` → nom, plaque et groupe de chaque balise.
   */
  private async getInventory(force = false) {
    if (!force && this.inventory && Date.now() - this.inventory.at < INVENTORY_TTL_MS) return this.inventory;

    const raw = await this.getRawCarGroups();
    const groupsRaw = normalizeGroups(raw);
    const groupName = new Map<string, string>();
    const groups: MonitorCarGroup[] = groupsRaw.map((g) => {
      const id = g.carGroupId !== undefined ? String(g.carGroupId) : undefined;
      const name = g.name ?? (id === "0" ? "defaultGroup" : undefined);
      if (id !== undefined && name) groupName.set(id, name);
      return {
        carGroupId: id,
        name,
        onlineCount: g.onlineCount,
        offlineCount: g.offlineCount,
        notActiveCount: g.notActiveCount,
        allCount: g.allCount,
      };
    });

    const cars = new Map<string, CarAllMessage>();
    const add = (c: CarAllMessage) => {
      if (c?.carId === undefined) return;
      const id = String(c.carId);
      const gid = c.carGroupId !== undefined ? String(c.carGroupId) : undefined;
      cars.set(id, {
        ...cars.get(id),
        ...c,
        carId: id,
        carGroupId: gid,
        groupName: (gid !== undefined ? groupName.get(gid) : undefined) ?? c.name ?? cars.get(id)?.groupName,
      });
    };
    for (const c of rootCars(raw)) add(c);
    for (const g of groupsRaw) for (const c of [...(g.allCars ?? []), ...(g.cars ?? [])]) add(c);

    const userId = await this.userId();
    const list = await this.request<CarAllMessage[]>("car/getByUserId.do", { userId });
    for (const c of list ?? []) add(c);

    this.inventory = { at: Date.now(), cars, groups };
    return this.inventory;
  }

  /** Réponse brute de `structure/getCarGroup.do` (forme variable selon le compte). */
  async getRawCarGroups(): Promise<unknown> {
    const userId = await this.userId();
    return this.request<unknown>("structure/getCarGroup.do", { targetUserId: userId });
  }

  // ---------------------------------------------------------------------------
  // Authentification
  // ---------------------------------------------------------------------------

  private async getSession(): Promise<Session> {
    if (this.session && Date.now() < this.session.expiresAt - TOKEN_REFRESH_MARGIN_MS) {
      return this.session;
    }
    if (!this.loginInFlight) {
      this.loginInFlight = this.login().finally(() => {
        this.loginInFlight = null;
      });
    }
    return this.loginInFlight;
  }

  private async login(): Promise<Session> {
    const wait = this.lastLoginAt + MIN_LOGIN_INTERVAL_MS - Date.now();
    if (wait > 0) {
      // Une fonction planifiée réessaiera au passage suivant plutôt que d'attendre ici.
      throw new WhatsGpsError(`Login WhatsGPS limité à 1/min (encore ${Math.ceil(wait / 1000)} s)`, "loginRate");
    }
    this.lastLoginAt = Date.now();
    const envelope = await this.send<WhatsGpsLogin>("user/login.do", {
      name: this.creds.user,
      password: this.creds.password,
      timeZoneSecond: "0", // UTC
      lang: "en",
    });
    const data = envelope.data;
    if (!data?.token) throw new WhatsGpsError("Connexion WhatsGPS : jeton absent de la réponse", "auth");
    this.session = {
      token: data.token,
      expiresAt: jwtExpiry(data.token) ?? Date.now() + 6 * 3600_000,
      userId: String(data.userId ?? ""),
      entId: String(data.entId ?? ""),
    };
    if (!this.session.userId) throw new WhatsGpsError("Connexion WhatsGPS : userId absent de la réponse", "auth");
    return this.session;
  }

  // ---------------------------------------------------------------------------
  // Transport
  // ---------------------------------------------------------------------------

  private async request<T>(endpoint: string, query: Record<string, string>, retried = false): Promise<T> {
    const session = await this.getSession();
    try {
      return (await this.send<T>(endpoint, query, session.token)).data as T;
    } catch (err) {
      if (retried || !(err instanceof WhatsGpsError)) throw err;
      if (err.kind === "token") {
        this.session = null; // jeton expiré ou révoqué : reconnexion puis un seul nouvel essai
        return this.request<T>(endpoint, query, true);
      }
      if (err.kind === "qps") {
        await sleep(1_500); // une autre fonction a appelé en même temps
        return this.request<T>(endpoint, query, true);
      }
      throw err;
    }
  }

  /** Envoie une requête GET, en respectant l'écart minimal entre deux appels. */
  private send<T>(endpoint: string, query: Record<string, string>, token?: string): Promise<WhatsGpsEnvelope<T>> {
    const run = async () => {
      const wait = this.lastCallAt + MIN_CALL_INTERVAL_MS - Date.now();
      if (wait > 0) await sleep(wait);
      this.lastCallAt = Date.now();

      const url = new URL(`${WHATSGPS_BASE_URL}/${endpoint}`);
      for (const [k, v] of Object.entries(query)) url.searchParams.set(k, v);
      const headers: Record<string, string> = {
        "X-Auth-Version": "1",
        "X-App-Key": this.creds.appKey,
        "X-Secret-Key": this.creds.secretKey,
        "Accept-Language": "en",
        Accept: "application/json",
      };
      if (token) headers.Token = token;

      try {
        this.onCall(endpoint);
      } catch {
        // le compteur de quota ne doit jamais bloquer un appel
      }

      let res: Response | undefined;
      let lastError: unknown;
      // Une coupure réseau passagère (ECONNRESET, ETIMEDOUT…) mérite un second essai.
      for (let attempt = 0; attempt < 2 && !res; attempt++) {
        if (attempt > 0) await sleep(2_000);
        try {
          res = await fetch(url, { method: "GET", headers, signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS) });
        } catch (err) {
          lastError = err;
        }
      }
      if (!res) {
        // Jamais l'URL dans le message : elle contient le mot de passe pour user/login.do.
        throw new WhatsGpsError(`Réseau WhatsGPS (${endpoint}) : ${describeNetworkError(lastError)}`, "network");
      }
      return this.parse<T>(res, endpoint);
    };
    const result = this.queue.then(run, run);
    this.queue = result.catch(() => undefined);
    return result;
  }

  private async parse<T>(res: Response, endpoint: string): Promise<WhatsGpsEnvelope<T>> {
    let envelope: WhatsGpsEnvelope<T>;
    try {
      envelope = parseJsonKeepingBigInts(await res.text()) as WhatsGpsEnvelope<T>;
    } catch {
      throw new WhatsGpsError(`${endpoint} : réponse non JSON (HTTP ${res.status})`, "api", res.status);
    }
    if (res.status === 200 && envelope.ret === 1) return envelope;

    const code = envelope.code !== undefined ? String(envelope.code) : undefined;
    const msg = envelope.msg ?? "erreur";
    const text = `${endpoint} : ${msg} (HTTP ${res.status}, code ${code ?? "?"})`;
    throw new WhatsGpsError(text, classify(res.status, code, msg), res.status, code);
  }
}

/** Classe une erreur WhatsGPS pour décider : reconnexion, nouvel essai ou abandon. */
export function classify(status: number, code: string | undefined, msg: string): WhatsGpsErrorKind {
  const m = msg.toLowerCase();
  if (m.includes("login rate limit")) return "loginRate";
  if (m.includes("qps")) return "qps";
  if (m.includes("quota")) return "quota"; // « Daily quota exhausted », « API daily quota exhausted »…
  if (m.includes("not allowed for this application")) return "forbidden";
  // Clés d'application : C08007 (absentes / invalides), C08003 (version), C06004 (désactivée), C08002 (IP)
  if (code === "C08007" || code === "C08003" || code === "C06004" || code === "C08002") return "auth";
  if (m.includes("token") || code === "C05002" || code === "-1002" || status === 401) return "token";
  return "api";
}

/**
 * La documentation annonce une liste de groupes, mais le compte peut renvoyer un
 * objet racine (groupe unique ou arbre) : on accepte une liste, un groupe isolé, ou
 * un objet dont un champ contient la liste (`children`, `list`, `groups`, `data`…),
 * en descendant récursivement dans les sous-groupes.
 */
export function normalizeGroups(raw: unknown): CarGroupDto[] {
  // Forme réelle du compte SOGELA : { cars: TreeCar[], groups: CarGroupDto[] }
  if (raw && typeof raw === "object" && !Array.isArray(raw) && Array.isArray((raw as { groups?: unknown }).groups)) {
    return normalizeGroups((raw as { groups: unknown[] }).groups);
  }
  const out: CarGroupDto[] = [];
  const seen = new Set<unknown>();
  const visit = (node: unknown, depth: number) => {
    if (!node || typeof node !== "object" || seen.has(node) || depth > 6) return;
    seen.add(node);
    if (Array.isArray(node)) {
      for (const n of node) visit(n, depth + 1);
      return;
    }
    const obj = node as Record<string, unknown>;
    const looksLikeGroup = "carGroupId" in obj || "allCars" in obj || "cars" in obj || "allCount" in obj;
    if (looksLikeGroup) out.push(obj as CarGroupDto);
    for (const [key, value] of Object.entries(obj)) {
      if (key === "cars" || key === "allCars" || key === "carStatus") continue;
      if (value && typeof value === "object") visit(value, depth + 1);
    }
  };
  visit(raw, 0);
  return out;
}

/** Balises listées à la racine de `structure/getCarGroup.do` (`{ cars: [...] }`). */
function rootCars(raw: unknown): CarAllMessage[] {
  if (raw && typeof raw === "object" && !Array.isArray(raw)) {
    const cars = (raw as { cars?: unknown }).cars;
    if (Array.isArray(cars)) return cars as CarAllMessage[];
  }
  return [];
}

/**
 * `run` de l'OpenAPI : 1 = en mouvement, 0 = à l'arrêt (vérifié au probe : run=1 à
 * 22 km/h, run=0 à 0 km/h). Converti vers les codes `runStatus` du portail utilisés
 * par `computeStatus` : 2 mouvement, 4 contact mis à l'arrêt (ralenti ≤ 10 min), 1 arrêt.
 */
export function runToRunStatus(s: CarStatusDto): number | undefined {
  if (s.runStatus !== undefined) return s.runStatus;
  if (s.run === undefined) return undefined;
  if (s.run === 1) return 2;
  return s.accStatus === 1 ? 4 : 1;
}

/** Structure d'une valeur JSON (types, clés, tailles) sans aucune valeur : pour le diagnostic. */
export function describeShape(value: unknown, depth = 0): string {
  const pad = "  ".repeat(depth);
  if (Array.isArray(value)) {
    const first = value[0];
    return `array[${value.length}]` + (first !== undefined && depth < 4 ? `\n${pad}  [0]: ${describeShape(first, depth + 1)}` : "");
  }
  if (value && typeof value === "object") {
    if (depth >= 4) return "object{…}";
    const lines = Object.entries(value as Record<string, unknown>).map(([k, v]) => {
      const t = Array.isArray(v) || (v && typeof v === "object") ? describeShape(v, depth + 1) : v === null ? "null" : typeof v;
      return `${pad}  ${k}: ${t}`;
    });
    return `object\n${lines.join("\n")}`;
  }
  return value === null ? "null" : typeof value;
}

/** Cause lisible d'un échec de fetch (undici cache le détail dans `err.cause`). */
function describeNetworkError(err: unknown): string {
  const e = err as { name?: string; message?: string; cause?: { code?: string; message?: string } } | undefined;
  if (e?.name === "TimeoutError") return `pas de réponse en ${REQUEST_TIMEOUT_MS / 1000} s`;
  const cause = e?.cause ? ` — ${[e.cause.code, e.cause.message].filter(Boolean).join(" : ")}` : "";
  return `${e?.message ?? String(err)}${cause}`;
}

/** `yyyy-MM-dd HH:mm:ss` en UTC, format attendu par les endpoints de période. */
export function formatUtc(d: Date): string {
  return d.toISOString().slice(0, 19).replace("T", " ");
}

function toMonitorCar(car: Partial<CarAllMessage> & { carId: string }, status?: CarStatusDto): MonitorCar {
  const s = status ?? car.carStatus;
  return {
    carId: String(car.carId),
    imei: car.imei ?? s?.imei,
    machineName: car.machineName,
    carNO: car.carNO,
    machineType: car.machineType ?? s?.machineType,
    simNO: car.simNO,
    // Jamais activée : ni date d'activation ni état reçu
    active: car.activeTime || s?.activeTime || s?.pointTime ? 1 : 0,
    carGroupId: car.carGroupId !== undefined ? String(car.carGroupId) : undefined,
    carGroupName: car.groupName,
    driverName: car.driverName,
    carStatus: s
      ? {
          lat: s.lat,
          lon: s.lon,
          latc: s.latc,
          lonc: s.lonc,
          speed: s.speed,
          dir: s.dir,
          pointTime: s.pointTime,
          heartTime: s.heartTime,
          staticTime: s.staticTime,
          pointType: s.pointType,
          runStatus: runToRunStatus(s),
          online: s.online,
          accStatus: s.accStatus,
          alarm: s.alarm,
          status: s.status,
          exData: s.exData,
          totalMileage: s.totalMileage,
          totalMileageType: s.totalMileageType,
        }
      : undefined,
  };
}

/**
 * Les identifiants WhatsGPS (entId, carId, userId…) sont des entiers de 19 chiffres,
 * au-delà de Number.MAX_SAFE_INTEGER : `JSON.parse` les arrondirait
 * (2046487407691300864 → 2046487407691300900) et les appels suivants viseraient
 * un mauvais identifiant. Tout entier de 16 chiffres ou plus est donc lu comme texte.
 * Les timestamps en ms (13 chiffres) restent des nombres.
 */
export function parseJsonKeepingBigInts(text: string): unknown {
  let out = "";
  let i = 0;
  while (i < text.length) {
    const ch = text[i];
    if (ch === '"') {
      let j = i + 1;
      while (j < text.length && text[j] !== '"') j += text[j] === "\\" ? 2 : 1;
      out += text.slice(i, j + 1);
      i = j + 1;
    } else if (ch === "-" || (ch >= "0" && ch <= "9")) {
      let j = i + 1;
      while (j < text.length && /[0-9.eE+-]/.test(text[j])) j++;
      const num = text.slice(i, j);
      out += /^-?\d{16,}$/.test(num) ? `"${num}"` : num;
      i = j;
    } else {
      out += ch;
      i++;
    }
  }
  return JSON.parse(out);
}

/** Date d'expiration (ms) lue dans le JWT, sans vérifier la signature. */
function jwtExpiry(token: string): number | null {
  try {
    const payload = JSON.parse(Buffer.from(token.split(".")[1], "base64url").toString("utf8"));
    return typeof payload.exp === "number" ? payload.exp * 1000 : null;
  } catch {
    return null;
  }
}

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
