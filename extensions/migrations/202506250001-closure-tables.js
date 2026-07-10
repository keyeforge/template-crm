/**
 * 闭包表（复合主键）Directus schema snapshot 无法导出字段定义，
 * 通过 custom migration 在 schema apply 之后创建物理表。
 */
export async function up(knex) {
  const hasDeptClosure = await knex.schema.hasTable('department_closure')
  if (!hasDeptClosure) {
    await knex.schema.createTable('department_closure', (table) => {
      table.integer('ancestor_id').notNullable()
      table.integer('descendant_id').notNullable()
      table.primary(['ancestor_id', 'descendant_id'])
    })
  }

  const hasUserClosure = await knex.schema.hasTable('user_reporting_closure')
  if (!hasUserClosure) {
    await knex.schema.createTable('user_reporting_closure', (table) => {
      table.uuid('manager_id').notNullable()
      table.uuid('subordinate_id').notNullable()
      table.primary(['manager_id', 'subordinate_id'])
    })
  }
}

export async function down(knex) {
  await knex.schema.dropTableIfExists('user_reporting_closure')
  await knex.schema.dropTableIfExists('department_closure')
}
