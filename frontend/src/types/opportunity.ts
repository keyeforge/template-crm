export interface Opportunity {
  id: number
  customer_id: number
  contact_id?: number | null
  name: string
  amount?: number | null
  probability?: number | null
  owner_id?: string | null
  owner_name?: string | null
  expected_close_date?: string | null
  notes?: string | null
}

export type OpportunityInput = Omit<Opportunity, 'id'>

export interface OpportunityListItem extends Opportunity {
  customer_name?: string
  contact_name?: string
}
