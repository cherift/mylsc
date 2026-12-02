/**
 * Formes des réponses de l'OpenAPI WhatsGPS
 * (https://s.apifox.cn/0a77a3c4-5e32-485f-9242-9375db76d12b). Tous les champs sont
 * optionnels car l'API omet souvent les valeurs vides. Les identifiants (19 chiffres)
 * arrivent sous forme de texte grâce à `parseJsonKeepingBigInts`.
 */

export interface WhatsGpsEnvelope<T> {
  ret?: number; // 1 = succès
  code?: string | number;
  msg?: string;
  data?: T;
  total?: number;
  time?: number; // epoch ms
}

/** `user/login.do` → data */
export interface WhatsGpsLogin {
  token?: string;
  userId?: string | number;
  entId?: string | number;
  userName?: string;
  name?: string;
  timeZoneSecond?: number;
  allCount?: number;
}

/** `CarStatusDto` (`carStatus/getByUserId.do`, et `carStatus` des autres réponses). */
export interface CarStatusDto {
  carId?: string | number;
  imei?: string;
  lat?: number;
  lon?: number;
  latc?: number;
  lonc?: number;
  /** km/h */
  speed?: number;
  dir?: number;
  /** epoch ms UTC */
  pointTime?: number;
  heartTime?: number;
  staticTime?: number;
  accTime?: number;
  pointType?: number;
  pointTypeDes?: string;
  /** OpenAPI : état de mouvement (`runStatus` du portail) */
  run?: number;
  /** portail */
  runStatus?: number;
  online?: number;
  /** -1 inconnu, 0 coupé, 1 allumé */
  accStatus?: number;
  alarm?: string;
  status?: string;
  exData?: string;
  totalMileage?: number;
  /** 1 compteur véhicule, 2 vitesse, 3 GPS */
  totalMileageType?: number;
  machineType?: number;
  activeTime?: string;
}

/** `CarAllMessage` / `TreeCar` (`structure/getCarGroup.do`). */
export interface CarAllMessage {
  carId: string;
  imei?: string;
  machineName?: string;
  carNO?: string;
  machineType?: number;
  simNO?: string;
  carGroupId?: string | number;
  /** Nom du groupe (CarAllMessage.name) */
  name?: string;
  /** Ajouté par le client : nom du groupe parent */
  groupName?: string;
  driverName?: string;
  activeTime?: string;
  serviceTime?: string;
  platformTime?: string;
  carStatus?: CarStatusDto;
}

export interface CarGroupDto {
  carGroupId?: string | number;
  name?: string;
  entId?: string;
  onlineCount?: number;
  offlineCount?: number;
  notActiveCount?: number;
  allCount?: number;
  cars?: CarAllMessage[];
  allCars?: CarAllMessage[];
}

/** Forme interne utilisée par les fonctions de synchronisation. */
export interface CarStatus {
  lat?: number;
  lon?: number;
  latc?: number;
  lonc?: number;
  /** km/h */
  speed?: number;
  /** cap en degrés */
  dir?: number;
  /** dernier point GPS, epoch ms UTC */
  pointTime?: number;
  /** dernière communication, epoch ms UTC */
  heartTime?: number;
  /** début de l'immobilisation en cours, epoch ms UTC */
  staticTime?: number;
  /** 0 non localisé, 1 satellite, 2 Beidou, 3 LBS, 4 wifi */
  pointType?: number;
  /** 0 non localisé, 1 arrêt, 2 mouvement, 3 excès de vitesse, 4 ralenti (contact, à l'arrêt) */
  runStatus?: number;
  /** 1 en ligne */
  online?: number;
  /** -1 inconnu, 0 coupé, 1 allumé */
  accStatus?: number;
  alarm?: string;
  status?: string;
  /** paires `clé=valeur` séparées par `;` (v en mV, res, ob, ov…) */
  exData?: string;
  totalMileage?: number;
  totalMileageType?: number;
}

export interface MonitorCar {
  carId: string;
  imei?: string;
  machineName?: string;
  carNO?: string;
  machineType?: number;
  simNO?: string;
  /** 1 activée */
  active?: number;
  carGroupId?: string;
  carGroupName?: string;
  driverName?: string;
  carStatus?: CarStatus;
}

export interface MonitorCarGroup {
  carGroupId?: string;
  carGroupName?: string;
  name?: string;
  entId?: string;
  onlineCount?: number;
  offlineCount?: number;
  notActiveCount?: number;
  allCount?: number;
  monitorCarsVoList?: MonitorCar[];
}

/** `position/mileageSta.do` → data (mètres) */
export interface WhatsGpsMileage {
  todayMileages?: number;
  totalMileages?: number;
  totalRuntimes?: number;
}

/** `position/mileageStaByDay.do` → data[] */
export interface WhatsGpsMileageDay {
  day?: string;
  /** mètres */
  mileage?: number;
  carId?: string | number;
  imei?: string;
  machineName?: string;
  overSpeedCount?: number;
  overSpeedValue?: number;
  stopCount?: number;
  fuelConsumptionSum?: number;
  startTime?: string;
  endTime?: string;
}

/** `carAlarm/getAllByPage.do` → data[] (`CarAlarm`) */
export interface WhatsGpsAlarm {
  alarmId?: string | number;
  alarmType?: number;
  /** texte `yyyy-MM-dd HH:mm:ss` (UTC, vérifié au probe) ou epoch ms */
  alarmTime?: string | number;
  pointTime?: string | number;
  carId?: string | number;
  machineName?: string;
  speed?: number;
  dir?: number;
  lat?: number;
  lon?: number;
  latC?: number;
  lonC?: number;
  fenceName?: string;
  remark?: string;
  isNew?: boolean;
  isRead?: number | boolean;
}

/**
 * `carFence/getByUserId.do` → data[] (`CarFence`, section « Device Fence » de la doc).
 * Non documentés : format de `points` (séparateurs, ordre lat/lon), unité de `radius`
 * (mètres supposés) et centre d'un cercle (1er point supposé) — vérifiés par le probe.
 */
export interface WhatsGpsFence {
  carFenceId?: string | number;
  name?: string;
  /** 0 cercle, 1 polygone, 2 zone administrative */
  type?: number;
  radius?: number;
  /** points dans le système de `mapType` */
  points?: string;
  /** points d'origine en WGS-84 */
  sourcePoints?: string;
  /** alarme d'entrée / de sortie activée dans le portail */
  inSwitch?: boolean;
  outSwitch?: boolean;
  /** 1 activée, 0 désactivée */
  isEnable?: number;
  fenceLimitSpeed?: number;
  openFenceSpeedLimit?: number;
  carNum?: number;
  associatedCarIds?: (string | number)[];
  areaName?: string;
  remark?: string;
  createTime?: string;
}
