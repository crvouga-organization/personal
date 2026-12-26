import { expect, test } from 'bun:test';
import { maintenanceWindow } from './maintenance-window';

test('idle gateway does no cleanup until traffic, then allows one retry', () => {
  const window = maintenanceWindow();
  expect(window.takeTick()).toBe(false);
  window.recordRequest();
  window.recordRequest();
  expect(window.takeTick()).toBe(true);
  expect(window.takeTick()).toBe(true);
  expect(window.takeTick()).toBe(false);
  expect(window.takeTick()).toBe(false);
  window.recordRequest();
  expect(window.takeTick()).toBe(true);
});

test('continued traffic keeps cleanup running at the normal cadence', () => {
  const window = maintenanceWindow();
  for (let minute = 0; minute < 10; minute++) {
    window.recordRequest();
    expect(window.takeTick()).toBe(true);
  }
  expect(window.takeTick()).toBe(true);
  expect(window.takeTick()).toBe(false);
});
