import { expect, test } from '@playwright/test';

test.describe('Dashboard smoke tests', () => {
  test('shows all six KPI cards', async ({ page }) => {
    await page.goto('/', { waitUntil: 'domcontentloaded' });

    const kpiTitles = [
      /Revenue/i,
      /Orders/i,
      /Average Order Value/i,
      /On-Time Delivery/i,
      /Average Review Score/i,
      /Repeat Customers/i,
    ];

    for (const titlePattern of kpiTitles) {
      const title = page.locator('.kpi-label').filter({ hasText: titlePattern });
      const card = page.locator('section.kpi').filter({ has: title });

      await expect(title).toBeVisible();
      await expect(title).toContainText(titlePattern);
      await expect(card).toBeVisible();
    }
  });

  test('filters the dashboard by month and restores All Months', async ({ page }) => {
    await page.goto('/', { waitUntil: 'domcontentloaded' });

    const monthSelector = page.getByRole('combobox', {
      name: 'Filter dashboard by month and year',
    });

    await expect(monthSelector).toBeVisible();
    await expect(monthSelector).toHaveValue('');
    await expect(monthSelector.locator('option:checked')).toHaveText('All Months');
    await expect(monthSelector.locator('option', { hasText: 'January 2017' })).toHaveCount(1);

    await monthSelector.selectOption({ label: 'January 2017' });
    await expect(monthSelector).toHaveValue('2017-01-01');

    await monthSelector.selectOption({ label: 'All Months' });
    await expect(monthSelector).toHaveValue('');
    await expect(monthSelector.locator('option:checked')).toHaveText('All Months');
  });
});
