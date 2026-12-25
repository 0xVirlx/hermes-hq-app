import { expect, jasper, test } from './support/fixture'

test.skip(process.platform !== 'linux', 'Linux hermes:// links')
test('a second-instance hermes://connect link opens the gateway review without replacing the draft', async ({
  hq: { app, page },
}) => {
  await jasper(page)
  const prompt = page.locator('#composer')
  await prompt.fill('Keep this draft.')
  await app.evaluate(({ app }) => {
    app.emit('second-instance', {} as Electron.Event, [
      'hq-bot',
      'hermes://connect?url=' + encodeURIComponent('https://studio.example.test'),
    ])
  })
  await expect(page.getByLabel('Gateway address')).toHaveValue('https://studio.example.test')
  await page.keyboard.press('Escape')
  await expect(prompt).toHaveValue('Keep this draft.')
})

test('a malformed hermes:// link is ignored', async ({ hq: { app, page } }) => {
  await jasper(page)
  const prompt = page.locator('#composer')
  await prompt.fill('Keep this draft.')
  await app.evaluate(({ app }) => {
    app.emit('second-instance', {} as Electron.Event, [
      'hq-bot',
      'hermes://connect?url=' + encodeURIComponent('http://studio.example.test/other'),
    ])
  })
  await page.waitForTimeout(200)
  await expect(prompt).toHaveValue('Keep this draft.')
  await expect(page.getByLabel('Gateway address')).toHaveCount(0)
})
