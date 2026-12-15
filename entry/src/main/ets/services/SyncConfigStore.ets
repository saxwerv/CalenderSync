import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

/** 苹果→华为日历同步的本地配置。 */
export interface AutoSyncConfig {
  enabled: boolean;
  intervalMin: number;
  lastSyncText: string;
}

/** 用 preferences 持久化自动同步配置（沿用 ICloudConfigStore 的模式）。 */
const PREF_NAME = 'apple_to_huawei_sync_config';
const KEY_ENABLED = 'enabled';
const KEY_INTERVAL = 'intervalMin';
const KEY_LAST = 'lastSyncText';

export class SyncConfigStore {
  private static pref: preferences.Preferences | undefined;

  private static async getPref(context: common.Context): Promise<preferences.Preferences> {
    if (SyncConfigStore.pref) {
      return SyncConfigStore.pref;
    }
    SyncConfigStore.pref = await preferences.getPreferences(context, PREF_NAME);
    return SyncConfigStore.pref;
  }

  /** 读取配置；没有则返回 null。 */
  static async load(context: common.Context): Promise<AutoSyncConfig | null> {
    const pref = await SyncConfigStore.getPref(context);
    const enabled = await pref.get(KEY_ENABLED, false) as boolean;
    const intervalMin = await pref.get(KEY_INTERVAL, 15) as number;
    const lastSyncText = await pref.get(KEY_LAST, '') as string;
    return { enabled: enabled, intervalMin: intervalMin, lastSyncText: lastSyncText };
  }

  /** 保存配置。 */
  static async save(context: common.Context, cfg: AutoSyncConfig): Promise<void> {
    const pref = await SyncConfigStore.getPref(context);
    await pref.put(KEY_ENABLED, cfg.enabled);
    await pref.put(KEY_INTERVAL, cfg.intervalMin);
    await pref.put(KEY_LAST, cfg.lastSyncText);
    await pref.flush();
  }
}
