import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import { credentialAlias } from './ServerModel';

function utf8(text: string): Uint8Array {
  return new util.TextEncoder().encodeInto(text);
}

function errorCode(error: Object): number {
  return (error as BusinessError).code;
}

function aliasQuery(serverId: string): asset.AssetMap {
  const query: asset.AssetMap = new Map();
  query.set(asset.Tag.ALIAS, utf8(credentialAlias(serverId)));
  return query;
}

function reportUnavailable(platformCode: number): void {
  recordDiagnostic({ level: 'warn', category: 'network', eventCode: 'CREDENTIAL_UNAVAILABLE', state: 'error', platformCode });
}

export class CredentialVault {
  async save(serverId: string, password: string): Promise<boolean> {
    const secret: Uint8Array = utf8(password);
    try {
      const attrs: asset.AssetMap = aliasQuery(serverId);
      attrs.set(asset.Tag.SECRET, secret);
      attrs.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
      await asset.add(attrs);
      return true;
    } catch (error) {
      if (errorCode(error as Object) !== asset.ErrorCode.DUPLICATED) {
        reportUnavailable(errorCode(error as Object));
        return false;
      }
    }
    try {
      const update: asset.AssetMap = new Map();
      update.set(asset.Tag.SECRET, secret);
      await asset.update(aliasQuery(serverId), update);
      return true;
    } catch (error) {
      reportUnavailable(errorCode(error as Object));
      return false;
    }
  }

  async load(serverId: string): Promise<string | undefined> {
    try {
      const query: asset.AssetMap = aliasQuery(serverId);
      query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
      const results: Array<asset.AssetMap> = await asset.query(query);
      if (results.length === 0) return undefined;
      const secret: asset.Value | undefined = results[0].get(asset.Tag.SECRET);
      if (!(secret instanceof Uint8Array)) return undefined;
      return new util.TextDecoder('utf-8').decodeToString(secret);
    } catch (error) {
      if (errorCode(error as Object) !== asset.ErrorCode.NOT_FOUND) reportUnavailable(errorCode(error as Object));
      return undefined;
    }
  }

  async remove(serverId: string): Promise<boolean> {
    try {
      await asset.remove(aliasQuery(serverId));
      return true;
    } catch (error) {
      const code: number = errorCode(error as Object);
      if (code === asset.ErrorCode.NOT_FOUND) return true;
      reportUnavailable(code);
      return false;
    }
  }
}
