type Stage =
  | 'configuration'
  | 'destination'
  | 'production'
  | 'source'
  | 'connect'
  | 'roles'
  | 'not_empty'
  | 'archive'
  | 'migrate'
  | 'conflict'
  | 'verify'
  | 'storage'
  | 'dump'
  | 'size'
  | 'baseline'
  | 'postgres'
  | 'identity'
  | 'workers_logs'
  | 'backup_logs'

/** Exposes a fixed operation stage without exposing its underlying error. */
export class OperationFailure extends Error {
  readonly stage: Stage

  constructor(stage: Stage) {
    super(stage)
    this.stage = stage
  }
}

/** Adds a stage to an error while preserving a more specific nested stage. */
export async function atStage<T>(
  stage: Stage,
  work: () => T | Promise<T>,
): Promise<T> {
  try {
    return await work()
  } catch (error) {
    if (error instanceof OperationFailure) throw error
    throw new OperationFailure(stage)
  }
}

/** Returns only a known stage for structured job logs. */
export function failureStage(error: unknown, fallback: Stage): Stage {
  return error instanceof OperationFailure ? error.stage : fallback
}
