import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { CalDavAccount } from './CalDavClient';

/**
 * iCloud CalDAV 配置的本地持久化。
 * 用 @ohos.data.preferences 存 Apple ID / App 专用密码 / 已发现的可写日历 URL。
 *
 * 说明：这是普通 preferences 存储，未做额外加密；密码是 App 专用密码（权限有限）。
 * 若需更高安全性，后续可换 Asset Store Kit 做安全存储。
 */

const PREF_NAME = 'icloud_caldav_config';
const KEY_APPLE_ID = 'appleId';
const KEY_PASSWORD = 'password';
const KEY_CALENDAR_URL = 'calendarUrl';
const KEY_CALENDAR_NAME = 'calendarName';

export class ICloudConfigStore {
  private static pref: preferences.Preferences | undefined;

  private static async getPref(context: common.Context): Promise<preferences.Preferences> {
    if (ICloudConfigStore.pref) {
      return ICloudConfigStore.pref;
    }
    ICloudConfigStore.pref = await preferences.getPreferences(context, PREF_NAME);
    return ICloudConfigStore.pref;
  }

  /** 读取已保存的 iCloud 配置，没有则返回 null。 */
  static async load(context: common.Context): Promise<CalDavAccount | null> {
    const pref = await ICloudConfigStore.getPref(context);
    const appleId = await pref.get(KEY_APPLE_ID, '') as string;
    const password = await pref.get(KEY_PASSWORD, '') as string;
    const calendarUrl = await pref.get(KEY_CALENDAR_URL, '') as string;
    const calendarName = await pref.get(KEY_CALENDAR_NAME, '') as string;
    if (!appleId || !password || !calendarUrl) {
      return null;
    }
    return { appleId: appleId, password: password, calendarUrl: calendarUrl, calendarName: calendarName };
  }

  /** 保存配置。 */
  static async save(context: common.Context, account: CalDavAccount): Promise<void> {
    const pref = await ICloudConfigStore.getPref(context);
    await pref.put(KEY_APPLE_ID, account.appleId);
    await pref.put(KEY_PASSWORD, account.password);
    await pref.put(KEY_CALENDAR_URL, account.calendarUrl);
    await pref.put(KEY_CALENDAR_NAME, account.calendarName);
    await pref.flush();
  }

  /** 清除配置。 */
  static async clear(context: common.Context): Promise<void> {
    const pref = await ICloudConfigStore.getPref(context);
    await pref.delete(KEY_APPLE_ID);
    await pref.delete(KEY_PASSWORD);
    await pref.delete(KEY_CALENDAR_URL);
    await pref.delete(KEY_CALENDAR_NAME);
    await pref.flush();
  }
}
