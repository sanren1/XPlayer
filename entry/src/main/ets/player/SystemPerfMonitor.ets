import { taskpool } from '@kit.ArkTS';
import { hidebug } from '@kit.PerformanceAnalysisKit';
import { SystemPerfStats } from './PlayerUiModel';

/** Runs in a taskpool worker so cross-process hidebug calls never block the UI thread. */
@Concurrent
function sampleCpuAndRss(): Array<number> {
  let appCpu: number = -1;
  try {
    const val: number = hidebug.getCpuUsage();
    if (Number.isFinite(val) && val >= 0) {
      appCpu = Math.round(val * 100);
    }
  } catch (_) {
    appCpu = -1;
  }

  let sysCpu: number = -1;
  try {
    const val: number = hidebug.getSystemCpuUsage();
    if (Number.isFinite(val) && val >= 0) {
      sysCpu = Math.round(val * 100);
    }
  } catch (_) {
    sysCpu = -1;
  }

  let rssMb: number = -1;
  try {
    const info: hidebug.RssInfo = hidebug.getRssInfo();
    const kb: number = Number(info.rss);
    if (Number.isFinite(kb) && kb >= 0) {
      rssMb = Math.round(kb / 1024);
    }
  } catch (_) {
    rssMb = -1;
  }

  return [appCpu, sysCpu, rssMb];
}

export async function sampleSystemPerf(): Promise<SystemPerfStats> {
  let cpuRssPromise: Promise<Array<number>>;
  try {
    cpuRssPromise = taskpool.execute(sampleCpuAndRss)
      .then((result: Object): Array<number> => {
        if (Array.isArray(result) && result.length >= 3) {
          return result as Array<number>;
        }
        return [-1, -1, -1];
      })
      .catch((): Array<number> => [-1, -1, -1]);
  } catch (_) {
    cpuRssPromise = Promise.resolve([-1, -1, -1]);
  }

  let gpuMemPromise: Promise<number>;
  try {
    gpuMemPromise = hidebug.getGraphicsMemory()
      .then((kb: number): number => (Number.isFinite(kb) && kb >= 0 ? Math.round(kb / 1024) : -1))
      .catch((): number => -1);
  } catch (_) {
    gpuMemPromise = Promise.resolve(-1);
  }

  const cpuRss: Array<number> = await cpuRssPromise;
  const gpuMemoryMb: number = await gpuMemPromise;
  return {
    appCpuPercent: cpuRss[0],
    systemCpuPercent: cpuRss[1],
    gpuMemoryMb: gpuMemoryMb,
    rssMemoryMb: cpuRss[2]
  };
}
