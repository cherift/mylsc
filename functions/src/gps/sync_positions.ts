import { FieldValue, Firestore, Timestamp, getFirestore } from "firebase-admin/firestore";
import { logger } from "firebase-functions";
import { COL, whatsGps } from "../config";
import { MonitorCar } from "../whatsgps/types";
import { TruckMatcher, TruckRef } from "./matching";
import { computeStatus, dayKey, haversineKm, isValidPosition, parseExData, toNumber, voltageFromExData } from "./status";

/** Au-delà, deux points ne sont pas reliés pour le calcul de distance (balise muette). */
const MAX_GAP_MS = 20 * 60_000;

/** Les camions changent rarement : on les relit au plus toutes les 10 minutes. */
const TRUCKS_CACHE_MS = 10 * 60_000;
let trucksCache: { at: number; trucks: TruckRef[] } | null = null;

async function loadTrucks(db: Firestore, force = false): Promise<TruckRef[]> {
  if (!force && trucksCache && Date.now() - trucksCache.at < TRUCKS_CACHE_MS) return trucksCache.trucks;
  const snap = await db.collection("trucks").get();
  const trucks = snap.docs
    .filter((d) => d.get("isActive") !== false)
    .map((d) => ({
      id: d.id,
      immatriculation: (d.get("immatriculation") as string) ?? "",
      numeroInterneFlotte: (d.get("numeroInterneFlotte") as string) ?? "",
      identifiantGPS: (d.get("identifiantGPS") as string | null) ?? null,
      fleetId: (d.get("fleetId") as string | null) ?? null,
    }));
  trucksCache = { at: Date.now(), trucks };
  return trucks;
}

const ts = (ms?: number) => (ms ? Timestamp.fromMillis(ms) : null);

/**
 * Une exécution de synchronisation (toutes les minutes) :
 *  1. dernier état de toutes les balises → `gps_devices/{carId}` ;
 *  2. nouveau point GPS → `gps_tracks/{carId}_{yyyyMMdd}.points[]` (historique V1) ;
 *  3. association automatique balise → camion quand elle est sans ambiguïté.
 */
export async function syncPositionsOnce(): Promise<Record<string, number>> {
  const db = getFirestore();
  const now = Date.now();

  const [cars, previousSnap, trucks] = await Promise.all([
    whatsGps().getMonitorCars(),
    db.collection(COL.devices).get(),
    loadTrucks(db),
  ]);
  const previous = new Map(previousSnap.docs.map((d) => [d.id, d.data()]));
  const matcher = new TruckMatcher(trucks.map((t) => ({ ...t })));

  let batch = db.batch();
  let ops = 0;
  const commits: Promise<unknown>[] = [];
  const queue = () => {
    if (++ops >= 450) {
      commits.push(batch.commit());
      batch = db.batch();
      ops = 0;
    }
  };

  let points = 0;
  let autoLinked = 0;
  let unlinked = 0;

  for (const car of cars) {
    const carId = String(car.carId);
    const prev = previous.get(carId);
    const s = car.carStatus ?? {};
    const status = computeStatus(car, now);
    const ex = parseExData(s.exData);

    // Km du jour, calculés à partir de nos points (économise le quota OpenAPI).
    const prevPointMs = (prev?.pointTime as Timestamp | undefined)?.toMillis() ?? 0;
    const pointMs = s.pointTime ?? 0;
    const isNewPoint = pointMs > prevPointMs && isValidPosition(s.lat, s.lon);
    const today = dayKey(now);
    let todayKm = prev?.todayKey === today ? ((prev?.todayKm as number | undefined) ?? 0) : 0;
    if (
      isNewPoint &&
      prev?.todayKey === today &&
      typeof prev?.lat === "number" &&
      typeof prev?.lon === "number" &&
      pointMs - prevPointMs <= MAX_GAP_MS &&
      dayKey(prevPointMs) === today
    ) {
      todayKm += haversineKm(prev.lat as number, prev.lon as number, s.lat!, s.lon!);
    }

    const match = matcher.match(car);
    if (match?.source === "auto") {
      matcher.markLinked(match.truck, carId);
      batch.update(db.collection("trucks").doc(match.truck.id), {
        identifiantGPS: carId,
        fournisseurGPS: "WhatsGPS",
        updatedAt: FieldValue.serverTimestamp(),
      });
      queue();
      autoLinked++;
      logger.info(`[gps] balise ${carId} (${car.machineName}) associée au camion ${match.truck.id}`);
    }
    if (!match) unlinked++;
    const truck = match?.truck;

    batch.set(
      db.collection(COL.devices).doc(carId),
      {
        carId,
        imei: car.imei ?? null,
        name: car.machineName ?? "",
        plate: car.carNO ?? "",
        groupId: car.carGroupId ?? null,
        groupName: car.carGroupName ?? null,
        activated: car.active !== 0,
        truckId: truck?.id ?? null,
        fleetId: truck?.fleetId ?? null,
        immatriculation: truck?.immatriculation ?? null,
        numeroInterneFlotte: truck?.numeroInterneFlotte ?? null,
        status,
        statusSince: prev?.status === status && prev?.statusSince ? prev.statusSince : Timestamp.fromMillis(now),
        lat: isValidPosition(s.lat, s.lon) ? s.lat : null,
        lon: isValidPosition(s.lat, s.lon) ? s.lon : null,
        speed: s.speed ?? 0,
        dir: s.dir ?? 0,
        runStatus: s.runStatus ?? null,
        accStatus: s.accStatus ?? -1,
        online: s.online === 1,
        pointType: s.pointType ?? null,
        pointTime: ts(s.pointTime),
        heartTime: ts(s.heartTime),
        staticTime: ts(s.staticTime),
        alarm: s.alarm ?? "",
        voltage: voltageFromExData(ex),
        batteryPercent: toNumber(ex.power),
        temperature: toNumber(ex.t),
        exData: ex,
        todayKey: today,
        todayKm: Math.round(todayKm * 100) / 100,
        updatedAt: FieldValue.serverTimestamp(),
      },
      { merge: true },
    );
    queue();

    // Nouveau point si la balise a envoyé une position plus récente que la dernière connue.
    if (isNewPoint) {
      batch.set(
        db.collection(COL.tracks).doc(`${carId}_${dayKey(pointMs)}`),
        {
          carId,
          day: dayKey(pointMs),
          truckId: truck?.id ?? null,
          fleetId: truck?.fleetId ?? null,
          points: FieldValue.arrayUnion(trackPoint(car)),
          lastPointTime: Timestamp.fromMillis(pointMs),
          updatedAt: FieldValue.serverTimestamp(),
        },
        { merge: true },
      );
      queue();
      points++;
    }
  }

  commits.push(batch.commit());
  await Promise.all(commits);
  if (autoLinked > 0) trucksCache = null; // relire les camions au prochain passage

  return { devices: cars.length, points, autoLinked, unlinked };
}

/** Point compact (~70 octets) : 1 440 points/jour restent loin de la limite de 1 Mo par document. */
function trackPoint(car: MonitorCar) {
  const s = car.carStatus!;
  return {
    t: s.pointTime!,
    lat: round(s.lat!, 6),
    lon: round(s.lon!, 6),
    s: s.speed ?? 0,
    d: s.dir ?? 0,
    a: s.accStatus ?? -1,
  };
}

const round = (v: number, digits: number) => Math.round(v * 10 ** digits) / 10 ** digits;
