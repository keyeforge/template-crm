import type { FollowUpType } from '@/types/customer'

export const followUpTypeMap: Record<FollowUpType, string> = {
  call: '电话',
  visit: '拜访',
  email: '邮件',
  meeting: '会议',
  other: '其他',
}

export const followUpTypeOptions = Object.entries(followUpTypeMap).map(
  ([value, label]) => ({
    label,
    value,
  }),
)
