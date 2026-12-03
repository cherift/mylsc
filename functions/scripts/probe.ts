/**
 * Vérification locale de l'OpenAPI WhatsGPS, sans Firebase (G.0.6).
 *
 *   cd functions
 *   WHATSGPS_USER='…' WHATSGPS_PASSWORD='…' WHATSGPS_OPENAPI_KEY='…' WHATSGPS_OPENAPI_SECRET='…' npm run probe
 *
 * Consomme environ 9 appels du quota (5 000/jour). Login limité à 1/min : ne pas
 * relancer plus d'une fois par minute. N'affiche jamais le jeton, le mot de passe
 * ni les clés.
 */

import { WhatsGpsClient, formatUtc } from "../src/whatsgps/client";
import { deviceKeys } from "../src/gps/matching";
import { computeStatus, parseExData, voltageFromExData } from "../src/gps/status";
import { parseAlarmTime } from "../src/gps/sync_alarms";
import { fenceGeometry } from "../src/gps/sync_zones";

const env = (k: string) => process.env[k] ?? "";
const calls: string[] = [];

async function main() {
  const client = new WhatsGpsClient(
    {
      user: env("WHATSGPS_USER"),
      password: env("WHATSGPS_PASSWORD"),
      appKey: env("WHATSGPS_OPENAPI_KEY"),
      secretKey: env("WHATSGPS_OPENAPI_SECRET"),
    },
    (endpoint) => calls.push(endpoint),
  );

  console.log("== Connexion (user/login.do)");
  console.log("userId :", await client.userId(), "· entId :", await client.entId());

  console.log("\n== Groupes (structure/getCarGroup.do + car/getByUserId.do)");
  for (const g of await client.getMonitorCarGroups()) {
    console.log(`- ${g.name} (${g.carGroupId}) : ${g.allCount} balises, ${g.onlineCount} en ligne, ${g.offlineCount} hors ligne, ${g.notActiveCount} inactives`);
  }

  console.log("\n== États bruts (carStatus/getByUserId.do)");
  const raw = await client.getCarStatuses();
  console.log("balises avec état :", raw.length);
  if (raw[0]) {
    const sample = raw.find((r) => r.pointTime) ?? raw[0];
    console.log("champs reçus :", Object.keys(sample).sort().join(", "));
    console.log({
      run: sample.run,
      speed: sample.speed,
      runStatus: sample.runStatus,
      online: sample.online,
      accStatus: sample.accStatus,
      totalMileage: sample.totalMileage,
      totalMileageType: sample.totalMileageType,
      activeTime: sample.activeTime,
      lat: sample.lat, lon: sample.lon, latc: sample.latc, lonc: sample.lonc,
    });
  }

  console.log("\n== Balises fusionnées (inventaire + états)");
  const cars = await client.getMonitorCars(); // réutilise l'inventaire en cache, 1 appel d'état
  console.log("total :", cars.length, "(attendu : 69)");
  const perGroup: Record<string, number> = {};
  const statusCounts: Record<string, number> = {};
  const exKeys = new Set<string>();
  let outsideGuinea = 0;
  let withoutName = 0;
  for (const c of cars) {
    perGroup[c.carGroupName ?? "?"] = (perGroup[c.carGroupName ?? "?"] ?? 0) + 1;
    const st = computeStatus(c);
    statusCounts[st] = (statusCounts[st] ?? 0) + 1;
    for (const k of Object.keys(parseExData(c.carStatus?.exData))) exKeys.add(k);
    const { lat, lon } = c.carStatus ?? {};
    if (lat && lon && (lat < 7 || lat > 13 || lon < -15.5 || lon > -7.5)) outsideGuinea++;
    if (!c.machineName && !c.carNO) withoutName++;
  }
  console.log("par groupe :", perGroup);
  console.log("statuts calculés :", statusCounts);
  console.log("balises sans nom ni plaque :", withoutName);
  console.log("clés exData vues :", [...exKeys].sort().join(", ") || "(aucune)");
  console.log("positions hors de Guinée (coordonnées à vérifier) :", outsideGuinea);

  console.log("\n== Exemples (3 balises actives)");
  const active = cars.filter((c) => c.carStatus?.pointTime).slice(0, 3);
  for (const c of active) {
    const s = c.carStatus ?? {};
    console.log({
      carId: c.carId,
      machineName: c.machineName,
      carNO: c.carNO,
      group: c.carGroupName,
      keys: deviceKeys(c),
      status: computeStatus(c),
      lat: s.lat, lon: s.lon,
      speed: s.speed, dir: s.dir, runStatus: s.runStatus, accStatus: s.accStatus, online: s.online,
      voltage: voltageFromExData(parseExData(s.exData)),
      pointTime: s.pointTime && new Date(s.pointTime).toISOString(),
      heartTime: s.heartTime && new Date(s.heartTime).toISOString(),
      exData: s.exData,
    });
  }

  const sample = active[0];
  if (sample) {
    console.log(`\n== Kilométrage (position/mileageSta.do, ${sample.machineName})`);
    console.log(await client.getMileage(sample.carId));

    const now = new Date();
    const start = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() - 1));
    const end = new Date(start.getTime() + 24 * 3600_000 - 1000);
    console.log(`\n== Veille (position/mileageStaByDay.do, ${formatUtc(start)} → ${formatUtc(end)})`);
    console.log(await client.getMileageByDay(sample.carId, start, end));
  }

  console.log("\n== Alarmes des dernières 24 h (carAlarm/getAllByPage.do, 5 éléments)");
  const alarms = await client.getAlarms(1, 5, new Date(Date.now() - 24 * 3600_000));
  console.log("reçues :", alarms.length);
  for (const a of alarms) {
    const t = parseAlarmTime(a.alarmTime);
    console.log({
      alarmId: a.alarmId, alarmType: a.alarmType, alarmTime: a.alarmTime,
      alarmTimeParsed: t && new Date(t).toISOString(),
      carId: a.carId, machineName: a.machineName, speed: a.speed, remark: a.remark, fenceName: a.fenceName,
      lat: a.lat, lon: a.lon,
    });
  }

  console.log("\n== Zones du portail (carFence/getByUserId.do)");
  const fences = await client.getFences();
  console.log("reçues :", fences.length);
  if (fences[0]) console.log("champs reçus :", Object.keys(fences[0]).sort().join(", "));
  const ref = cars.find((c) => c.carStatus?.lat)?.carStatus;
  for (const f of fences.slice(0, 5)) {
    const g = fenceGeometry(f, ref?.lat && ref.lon ? { lat: ref.lat, lon: ref.lon } : undefined);
    console.log({
      carFenceId: f.carFenceId, name: f.name, type: f.type, radius: f.radius,
      points: f.points?.slice(0, 120), sourcePoints: f.sourcePoints?.slice(0, 120),
      inSwitch: f.inSwitch, outSwitch: f.outSwitch, isEnable: f.isEnable, carNum: f.carNum,
      interpreted: { shape: g.shape, center: g.center, radiusM: g.radiusM, points: g.points.length, first: g.points[0] },
    });
  }

  console.log(`\n== Appels consommés : ${calls.length}`, calls);
}

main().catch((err) => {
  console.error("ÉCHEC :", err.message, err.kind ? `(${err.kind})` : "");
  console.error(`Appels consommés : ${calls.length}`);
  process.exit(1);
});
