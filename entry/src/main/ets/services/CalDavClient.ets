import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';

/**
 * iCloud CalDAV 客户端（方案 A：远场）。
 *
 * 链路：华为端用 Apple ID + App 专用密码，直接向 iCloud 的 CalDAV 服务写入/读取日程，
 *        iCloud 自动同步到 iPhone 系统日历（iPhone 端零开发）。
 *
 * 和 verify_icloud_caldav.py 的 Python 验证逻辑一一对应：
 *   PROPFIND current-user-principal → PROPFIND calendar-home-set → PROPFIND 日历列表
 *   → PUT .ics 写入 / REPORT calendar-query 读取
 *
 * 注意：Apple 要求用「App 专用密码」（不是登录密码），账号需开启双重认证。
 */

const CALDAV_HOST = 'https://caldav.icloud.com';
const DAV_NS = 'DAV:';
const CALDAV_NS = 'urn:ietf:params:xml:ns:caldav';

const PROPFIND_PRINCIPAL = `<?xml version="1.0" encoding="utf-8"?>
<d:propfind xmlns:d="DAV:"><d:prop><d:current-user-principal/></d:prop></d:propfind>`;

const PROPFIND_HOME = `<?xml version="1.0" encoding="utf-8"?>
<d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
<d:prop><c:calendar-home-set/></d:prop></d:propfind>`;

const PROPFIND_CALENDARS = `<?xml version="1.0" encoding="utf-8"?>
<d:propfind xmlns:d="DAV:">
<d:prop><d:resourcetype/><d:displayname/></d:prop></d:propfind>`;

/** 一条从 iCloud 读回来的日程。 */
export interface CalDavEvent {
  uid: string;
  title: string;
  /** iCalendar 原始 DTSTART（如 20261215T100000Z） */
  start: string;
  end: string;
  location?: string;
  notes?: string;
}

/** 一个 iCloud 日历（名称 + URL）。 */
export interface CalDavCalendar {
  name: string;
  url: string;
}

export interface CalDavWriteResult {
  ok: boolean;
  code: number;
  message: string;
  eventUrl?: string;
}

export interface CalDavDiscoverResult {
  ok: boolean;
  message: string;
  calendarUrl?: string;
  calendarName?: string;
}

export interface CalDavReadResult {
  ok: boolean;
  message: string;
  events: CalDavEvent[];
}

/** iCloud 服务发现结果（保存起来，后续直接用）。 */
export interface CalDavAccount {
  appleId: string;
  password: string;
  calendarUrl: string;
  calendarName: string;
}

export class CalDavClient {
  // ============ 认证头 ============

  private basicAuth(appleId: string, password: string): string {
    const helper = new util.Base64Helper();
    const enc = helper.encodeToStringSync(new util.TextEncoder().encodeInto(appleId + ':' + password));
    return 'Basic ' + enc;
  }

  // ============ 通用请求 ============

  private async request(method: string, url: string, body: string | undefined,
                      contentType: string, auth: string,
                      extraHeaders?: Record<string, string>): Promise<[number, string]> {
    const request = http.createHttp();
    try {
      const headers: Record<string, string> = {
        'Authorization': auth,
        'User-Agent': 'ToAppleCalendar/1.0',
      };
      if (body !== undefined) {
        headers['Content-Type'] = contentType;
      }
      if (extraHeaders) {
        for (const k of Object.keys(extraHeaders)) {
          headers[k] = extraHeaders[k];
        }
      }
      // http.RequestMethod 枚举只有标准方法；PROPFIND / REPORT 要走 customMethod（API 23+）
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: headers,
        extraData: body,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 15000,
        readTimeout: 15000,
      };
      const std = this.stdMethod(method);
      if (std !== null) {
        options.method = std;
      } else {
        options.customMethod = method;
      }
      const response = await request.request(url, options);
      const text: string = typeof response.result === 'string'
        ? response.result
        : JSON.stringify(response.result);
      return [response.responseCode, text];
    } catch (e) {
      const err = e as BusinessError;
      return [-1, (err && err.message) ? err.message : String(e)];
    } finally {
      request.destroy();
    }
  }

  /** 把字符串方法名映射到 http.RequestMethod 枚举；非标准方法返回 null（走 customMethod）。 */
  private stdMethod(method: string): http.RequestMethod | null {
    switch (method.toUpperCase()) {
      case 'GET': return http.RequestMethod.GET;
      case 'POST': return http.RequestMethod.POST;
      case 'PUT': return http.RequestMethod.PUT;
      case 'DELETE': return http.RequestMethod.DELETE;
      case 'HEAD': return http.RequestMethod.HEAD;
      case 'OPTIONS': return http.RequestMethod.OPTIONS;
      default: return null;
    }
  }

  // ============ 服务发现 ============

  /**
   * 完成 iCloud CalDAV 的服务发现，拿到可写日历 URL。
   * 需要 Apple ID + App 专用密码。成功即返回 calendarUrl，可保存复用。
   */
  async discover(appleId: string, password: string): Promise<CalDavDiscoverResult> {
    const auth = this.basicAuth(appleId, password);

    // 1) current-user-principal
    let res: [number, string] = await this.request('PROPFIND', CALDAV_HOST + '/', PROPFIND_PRINCIPAL,
      'application/xml; charset=utf-8', auth, { 'Depth': '0' });
    let code: number = res[0];
    let body: string = res[1];
    if (code !== 207) {
      return { ok: false, message: this.authErrorHint(code) };
    }
    const principal = this.extractHref(body, DAV_NS, 'current-user-principal');
    if (!principal) {
      return { ok: false, message: '解析失败：找不到 current-user-principal' };
    }
    const principalUrl = this.joinUrl(CALDAV_HOST, principal);

    // 2) calendar-home-set
    res = await this.request('PROPFIND', principalUrl, PROPFIND_HOME,
      'application/xml; charset=utf-8', auth, { 'Depth': '0' });
    code = res[0];
    body = res[1];
    if (code !== 207) {
      return { ok: false, message: '发现日历仓库失败（HTTP ' + code + '）' };
    }
    const home = this.extractHref(body, CALDAV_NS, 'calendar-home-set');
    if (!home) {
      return { ok: false, message: '解析失败：找不到 calendar-home-set' };
    }
    const homeUrl = this.joinUrl(CALDAV_HOST, home);

    // 3) 列出日历
    res = await this.request('PROPFIND', homeUrl, PROPFIND_CALENDARS,
      'application/xml; charset=utf-8', auth, { 'Depth': '1' });
    code = res[0];
    body = res[1];
    if (code !== 207) {
      return { ok: false, message: '列出日历失败（HTTP ' + code + '）' };
    }
    const calendars = this.parseCalendars(body, CALDAV_HOST);
    if (calendars.length === 0) {
      return { ok: false, message: '没有找到可写日历，请在 iPhone 上确认 iCloud 日历已开启' };
    }
    // 优先"个人/Home"，避开"提醒"
    let chosen = calendars[0];
    for (const c of calendars) {
      if (c.name.indexOf('提醒') < 0 && (c.name.indexOf('个人') >= 0 || c.name.indexOf('Home') >= 0)) {
        chosen = c;
        break;
      }
    }
    return { ok: true, message: '发现成功', calendarUrl: chosen.url, calendarName: chosen.name };
  }

  // ============ 写入 ============

  /** 写入一条日程到指定 calendarUrl。 */
  async writeEvent(account: CalDavAccount, title: string, startISO: string, endISO: string,
                   notes?: string, location?: string): Promise<CalDavWriteResult> {
    const auth = this.basicAuth(account.appleId, account.password);
    const now = new Date();
    const uid = this.newUid();
    const ics = this.buildIcs(uid, title, startISO, endISO, now, notes, location);
    const eventUrl = account.calendarUrl.replace(/\/$/, '') + '/' + uid + '.ics';

    const res: [number, string] = await this.request('PUT', eventUrl, ics,
      'text/calendar; charset=utf-8', auth, { 'If-None-Match': '*' });
    const code: number = res[0];
    const body: string = res[1];
    if (code === 200 || code === 201 || code === 204) {
      return { ok: true, code: code, message: '已写入 iCloud 日历（' + account.calendarName + '）', eventUrl: eventUrl };
    }
    return { ok: false, code: code, message: this.writeErrorHint(code, body) };
  }

  // ============ 读取 ============

  /**
   * 读 iCloud 日历里某个时间范围的日程。
   * fromISO / toISO 用 ISO8601（如 2026-12-15T00:00:00+08:00）。
   */
  async readEvents(account: CalDavAccount, fromISO: string, toISO: string): Promise<CalDavReadResult> {
    const auth = this.basicAuth(account.appleId, account.password);
    const start = this.toIcalUtc(fromISO);
    const end = this.toIcalUtc(toISO);
    if (!start || !end) {
      return { ok: false, message: '时间格式无效', events: [] };
    }
    const reportBody = `<?xml version="1.0" encoding="utf-8"?>
<c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <d:prop><d:getetag/><c:calendar-data/></d:prop>
  <c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VEVENT">
    <c:time-range start="${start}" end="${end}"/>
  </c:comp-filter></c:comp-filter></c:filter>
</c:calendar-query>`;

    const res: [number, string] = await this.request('REPORT', account.calendarUrl, reportBody,
      'application/xml; charset=utf-8', auth, { 'Depth': '1' });
    const code: number = res[0];
    const body: string = res[1];
    if (code !== 207) {
      return { ok: false, message: '读取失败（HTTP ' + code + '）', events: [] };
    }
    const events = this.parseEvents(body);
    return { ok: true, message: '读取到 ' + events.length + ' 条日程', events: events };
  }

  // ============ iCalendar 工具 ============

  private newUid(): string {
    return 'toapplecalendar-' + Date.now() + '-' + Math.floor(Math.random() * 100000) + '@local';
  }

  /** 把 ISO8601 本地/带时区时间转成 iCalendar UTC 格式 yyyymmddThhmmssZ。 */
  private toIcalUtc(iso: string): string {
    const d = new Date(iso);
    if (isNaN(d.getTime())) {
      return '';
    }
    const pad = (n: number): string => (n < 10 ? '0' : '') + n;
    return d.getUTCFullYear() + pad(d.getUTCMonth() + 1) + pad(d.getUTCDate()) +
      'T' + pad(d.getUTCHours()) + pad(d.getUTCMinutes()) + pad(d.getUTCSeconds()) + 'Z';
  }

  private buildIcs(uid: string, title: string, startISO: string, endISO: string,
                   now: Date, notes?: string, location?: string): string {
    const dtStamp = this.toIcalUtc(now.toISOString());
    const dtStart = this.toIcalUtc(startISO);
    const dtEnd = this.toIcalUtc(endISO);
    const lines: string[] = [
      'BEGIN:VCALENDAR',
      'VERSION:2.0',
      'PRODID:-//ToAppleCalendar//CalDAV//CN',
      'CALSCALE:GREGORIAN',
      'BEGIN:VEVENT',
      'UID:' + uid,
      'DTSTAMP:' + dtStamp,
      'DTSTART:' + dtStart,
      'DTEND:' + dtEnd,
      'SUMMARY:' + this.escapeIcs(title),
    ];
    if (notes && notes.length > 0) {
      lines.push('DESCRIPTION:' + this.escapeIcs(notes));
    }
    if (location && location.length > 0) {
      lines.push('LOCATION:' + this.escapeIcs(location));
    }
    lines.push('END:VEVENT');
    lines.push('END:VCALENDAR');
    lines.push('');
    return lines.join('\r\n');
  }

  private escapeIcs(s: string): string {
    return s.replace(/\\/g, '\\\\').replace(/;/g, '\\;').replace(/,/g, '\\,').replace(/\n/g, '\\n');
  }

  // ============ XML 解析工具（不依赖 DOM 库，手工扫） ============

  /** 找某个元素下的 <d:href>（用于 principal / home-set）。 */
  private extractHref(xml: string, ns: string, localName: string): string | undefined {
    // 匹配 <localName ...>...</localName>，再在其中找 <x:href>
    const re = new RegExp('<(?:[\\w-]+:)?' + localName + '[^>]*>([\\s\\S]*?)</(?:[\\w-]+:)?' + localName + '>');
    const m = xml.match(re);
    if (!m) {
      return undefined;
    }
    const inner = m[1];
    const hrefMatch = inner.match(/<(?:[\w-]+:)?href[^>]*>([\s\S]*?)<\/(?:[\w-]+:)?href>/);
    return hrefMatch ? hrefMatch[1].trim() : undefined;
  }

  /** 解析 PROPFIND 日历列表响应。 */
  private parseCalendars(xml: string, host: string): CalDavCalendar[] {
    const out: CalDavCalendar[] = [];
    const respRe = /<[^>]*response[^>]*>([\s\S]*?)<\/[^>]*response>/g;
    let m: RegExpExecArray | null;
    while ((m = respRe.exec(xml)) !== null) {
      const block = m[1];
      // 必须是 calendar 资源（含 <calendar/> 或 <c:calendar/>）
      if (!/<(?:[\w-]+:)?calendar[\s/>]/.test(block)) {
        continue;
      }
      const hrefMatch = block.match(/<(?:[\w-]+:)?href[^>]*>([\s\S]*?)<\/(?:[\w-]+:)?href>/);
      const nameMatch = block.match(/<(?:[\w-]+:)?displayname[^>]*>([\s\S]*?)<\/(?:[\w-]+:)?displayname>/);
      if (!hrefMatch) {
        continue;
      }
      const href = hrefMatch[1].trim();
      const name = nameMatch ? nameMatch[1].trim() : '(无名称)';
      out.push({ name: name, url: this.joinUrl(host, href) });
    }
    return out;
  }

  /** 解析 REPORT calendar-query 响应里的 calendar-data（.ics）。 */
  private parseEvents(xml: string): CalDavEvent[] {
    const events: CalDavEvent[] = [];
    const dataRe = /<(?:[\w-]+:)?calendar-data[^>]*>([\s\S]*?)<\/(?:[\w-]+:)?calendar-data>/g;
    let m: RegExpExecArray | null;
    while ((m = dataRe.exec(xml)) !== null) {
      const ics = this.decodeXmlEntities(m[1]);
      // 一个 calendar-data 里可能有多个 VEVENT
      const veventRe = /BEGIN:VEVENT([\s\S]*?)END:VEVENT/g;
      let v: RegExpExecArray | null;
      while ((v = veventRe.exec(ics)) !== null) {
        const block = v[1];
        const ev: CalDavEvent = {
          uid: this.prop(block, 'UID') || '',
          title: this.prop(block, 'SUMMARY') || '(无标题)',
          start: this.prop(block, 'DTSTART') || '',
          end: this.prop(block, 'DTEND') || '',
        };
        const loc = this.prop(block, 'LOCATION');
        if (loc) {
          ev.location = loc;
        }
        const desc = this.prop(block, 'DESCRIPTION');
        if (desc) {
          ev.notes = desc;
        }
        events.push(ev);
      }
    }
    return events;
  }

  private prop(block: string, name: string): string | undefined {
    const re = new RegExp('^' + name + '[^:\\r\\n]*:([^\\r\\n]*)', 'm');
    const m = block.match(re);
    if (!m) {
      return undefined;
    }
    return m[1].replace(/\\n/g, '\n').replace(/\\,/g, ',').replace(/\\;/g, ';').replace(/\\\\/g, '\\').trim();
  }

  private decodeXmlEntities(s: string): string {
    return s.replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>')
      .replace(/&quot;/g, '"').replace(/&#39;/g, "'");
  }

  private joinUrl(base: string, href: string): string {
    if (href.indexOf('http://') === 0 || href.indexOf('https://') === 0) {
      return href;
    }
    return base.replace(/\/$/, '') + '/' + href.replace(/^\//, '');
  }

  // ============ 错误提示 ============

  private authErrorHint(code: number): string {
    if (code === 401) {
      return '认证失败（401）：确认用的是 App 专用密码，不是登录密码；账号需已开启双重认证';
    }
    if (code === 403) {
      return '权限不足或账号被限流（403），稍后重试；确认 iCloud 日历已开启';
    }
    if (code === 404) {
      return '地址不对（404）';
    }
    if (code === -1) {
      return '网络不通：检查网络连接';
    }
    return '连接失败（HTTP ' + code + '）';
  }

  private writeErrorHint(code: number, body: string): string {
    let detail = '';
    if (body && body.length > 0) {
      detail = '：' + body.substring(0, 120);
    }
    if (code === 401) {
      return '写入失败：认证失效（401）' + detail;
    }
    if (code === 403) {
      return '写入失败：权限不足（403）' + detail;
    }
    if (code === 412) {
      return '写入失败：该 UID 已存在（412）' + detail;
    }
    return '写入失败（HTTP ' + code + '）' + detail;
  }
}
