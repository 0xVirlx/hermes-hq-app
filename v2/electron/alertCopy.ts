export function alertFailureDetail(platform: NodeJS.Platform = process.platform): string {
  return platform === 'linux'
    ? 'Could not deliver an alert. Check notification settings and that a notification service is running.'
    : 'Could not deliver an alert. Check notification permissions in System Settings.'
}
