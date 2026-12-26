// Keep one extra tick for retries after the last request. A permanent
// dependency failure must not turn an idle gateway into a polling loop.
export function maintenanceWindow() {
  let remaining = 0;
  return {
    recordRequest() {
      remaining = 2;
    },
    takeTick() {
      if (remaining === 0) return false;
      remaining--;
      return true;
    },
  };
}
